"""Always-on local Camtro/Aiwit event recorder (Python 3.11+)."""

from __future__ import annotations

import argparse
import ipaddress
import hmac
import hashlib
import json
import logging
import os
import queue
import re
import secrets
import shutil
import signal
import socket
import ssl
import struct
import subprocess
import sys
import threading
import time
import urllib.parse
import urllib.request
import uuid
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
from pathlib import Path
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from Crypto.Cipher import AES
from push_notifications import PushNotifications


LOG = logging.getLogger("local_recorder")
COMMAND_HOST = "8.222.190.34"
COMMAND_PORT = 8891
COMMAND_SECRET = "eead%Hb27Zf$ v#vG".replace(" ", "")
SIGN_SUFFIX = "EKDB_ni&Hb&Zt&zz^7qn9"
XOR_KEY = b"jq_Q#`@Ui{&Nx:1HVMrvw$zKT[GX<9Wg"
EVENT_COMMANDS = {"motion": "motion", "pir": "motion", "doorbell": "ring", "call": "ring", "ring": "ring"}
CLIP_SECONDS = 30
DISCOVERY_PORT = 8766
DISCOVERY_REQUEST = b"DOORBELL_DISCOVER_V1"
KEYCHAIN_SERVICE = "com.smartdoorbell.local-recorder.aiwit"


def ffmpeg_executable() -> str:
    try:
        from imageio_ffmpeg import get_ffmpeg_exe

        return get_ffmpeg_exe()
    except (ImportError, RuntimeError):
        binary = shutil.which("ffmpeg")
        if binary is None:
            raise RuntimeError("Install FFmpeg or imageio-ffmpeg to save MP4 clips")
        return binary


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()


def mask(payload: bytes) -> bytes:
    return b"\x90" + bytes(11) + bytes(value ^ XOR_KEY[index % len(XOR_KEY)] for index, value in enumerate(payload))


def unmask(packet: bytes) -> bytes:
    if len(packet) <= 12 or packet[0] != 0x90:
        return packet
    return bytes(value ^ XOR_KEY[index % len(XOR_KEY)] for index, value in enumerate(packet[12:]))


def event_type_from_message(message: dict) -> str | None:
    command = message.get("cmd")
    if command in ("wakeup", "preview-start"):
        return {"RING": "ring", "PIR": "motion"}.get(str(message.get("wakeup_type") or "").upper())
    return EVENT_COMMANDS.get(command)


class JsonObjects:
    """Extract adjacent JSON objects from the command socket."""

    def __init__(self) -> None:
        self.buffer = ""
        self.decoder = json.JSONDecoder()

    def feed(self, chunk: bytes) -> list[dict]:
        self.buffer += chunk.decode("utf-8", errors="replace")
        result = []
        while self.buffer:
            start = self.buffer.find("{")
            if start < 0:
                self.buffer = ""
                break
            self.buffer = self.buffer[start:]
            try:
                value, end = self.decoder.raw_decode(self.buffer)
            except json.JSONDecodeError:
                if len(self.buffer) > 1024 * 1024:
                    raise ValueError("Command response exceeds 1 MiB")
                break
            self.buffer = self.buffer[end:]
            if isinstance(value, dict):
                result.append(value)
        return result


class EventQueue(queue.Queue[tuple[str, str]]):
    """Drop adjacent duplicate triggers while allowing later button presses."""

    def __init__(self) -> None:
        super().__init__()
        self._seen: dict[tuple[str, str], float] = {}
        self._seen_lock = threading.Lock()
        self._realtime_events: dict[tuple[str, str], list[datetime]] = {}
        self._realtime_seen: dict[tuple[str, str], float] = {}
        self._sources: dict[tuple[str, str], list[bool]] = {}

    def put(self, item: tuple[str, str], block: bool = True, timeout: float | None = None) -> None:
        with self._seen_lock:
            now = time.monotonic()
            window = 2 if item[0] == "ring" else 10
            if now - self._seen.get(item, 0) < window:
                return
            self._seen[item] = now
            self._sources.setdefault(item, []).append(False)
            super().put(item, block=block, timeout=timeout)

    def put_realtime(self, item: tuple[str, str]) -> None:
        with self._seen_lock:
            elapsed = time.monotonic()
            window = 2 if item[0] == "ring" else 10
            if elapsed - self._realtime_seen.get(item, 0) < window or elapsed - self._seen.get(item, 0) < window:
                return
            self._seen[item] = elapsed
            self._realtime_seen[item] = elapsed
            now = datetime.now(timezone.utc)
            previous = self._realtime_events.get(item, [])
            self._realtime_events[item] = [date for date in previous if (now - date).total_seconds() < 180]
            self._realtime_events[item].append(now)
            self._sources.setdefault(item, []).append(True)
            super().put(item)

    def take_source(self, item: tuple[str, str]) -> bool:
        with self._seen_lock:
            sources = self._sources.get(item, [])
            if not sources:
                return False
            realtime = sources.pop(0)
            if not sources:
                self._sources.pop(item, None)
            return realtime

    def put_index(self, item: tuple[str, str], clip_time: datetime | None) -> None:
        with self._seen_lock:
            if clip_time is not None:
                realtime = self._realtime_events.get(item, [])
                match = next((index for index, date in enumerate(realtime)
                              if abs((clip_time - date).total_seconds()) <= 90), None)
                if match is not None:
                    realtime.pop(match)
                    LOG.info("Skipped event-index duplicate for %s", item[0])
                    return
        self.put(item)

    def mark_failed(self, item: tuple[str, str], realtime: bool) -> None:
        """Allow the event index to retry a realtime trigger without video."""
        with self._seen_lock:
            if realtime:
                pending = self._realtime_events.get(item, [])
                if pending:
                    pending.pop(0)
            self._seen.pop(item, None)


class CloudEventPoller:
    """Use the clip index as a fallback when a shared account has no socket devices."""

    def __init__(self, config: Config, events: EventQueue) -> None:
        self.config = config
        self.events = events
        self.seen: set[tuple[str, str]] = set()
        self.initialized = False
        self.session_id: str | None = None

    def _items(self) -> list[tuple[str, dict]]:
        if self.session_id is None:
            password = _stored_password(self.config)
            if not password:
                raise RuntimeError("Aiwit password is unavailable for event polling")
            self.session_id = _login_rest(self.config.account, password, self.config.client_id)["content"]["session_id"]
        today = datetime.now(timezone(timedelta(hours=8))).date()
        clips = []
        for day in (today, today - timedelta(days=1)):
            for camera in self.config.cameras:
                url = "https://api.v2.gdxp.com/oss_get_files_v8/" + "/".join(
                    urllib.parse.quote(value, safe="") for value in
                    (self.session_id, day.strftime("%Y%m%d"), camera, "1", "0", "0"))
                request = urllib.request.Request(url, headers=_login_headers(self.config.client_id))
                with urllib.request.urlopen(request, timeout=20) as response:
                    data = json.load(response)
                if data.get("resultCode") != 0:
                    raise RuntimeError(f"Aiwit event index failed: {data.get('resultCode')}")
                clips.extend((camera, item) for item in (data.get("content") or {}).get("items", []))
        return clips

    def ingest(self, clips: list[tuple[str, dict]]) -> None:
        current = {(camera, str(item["fileName"])): item for camera, item in clips
                   if isinstance(item, dict) and item.get("fileName")}
        if not self.initialized:
            self.seen.update(current)
            self.initialized = True
            LOG.info("Event index baseline contains %d clip(s)", len(current))
            return
        new = [(camera, item) for (camera, filename), item in current.items()
               if (camera, filename) not in self.seen]
        self.seen.update(current)
        for camera, item in sorted(new, key=lambda entry: entry[1].get("time", "")):
            event_type = {"pir": "motion", "key": "ring"}.get(str(item.get("type", "")).lower())
            if event_type:
                LOG.info("New %s in Aiwit event index for %s at %s", event_type, camera, item.get("time"))
                try:
                    clip_time = datetime.fromisoformat(str(item["time"]))
                    if clip_time.tzinfo is None:
                        clip_time = clip_time.replace(tzinfo=timezone(timedelta(hours=8)))
                except (KeyError, ValueError, TypeError):
                    clip_time = None
                self.events.put_index((event_type, camera), clip_time)

    def run(self, stop: threading.Event) -> None:
        while not stop.is_set():
            try:
                self.ingest(self._items())
            except Exception:
                self.session_id = None
                LOG.exception("Could not poll the Aiwit event index")
            stop.wait(10)


@dataclass(frozen=True)
class Config:
    account: str
    client_id: str
    cameras: dict[str, str]
    output_dir: Path
    api_token: str
    use_kcp: bool = False
    path: Path | None = None
    camera_output_dirs: dict[str, Path] = field(default_factory=dict)
    archive_dirs: list[Path] = field(default_factory=list)
    lan_auto_pairing: bool = False
    separate_camera_dirs: bool = False
    history_settings: dict[str, dict] = field(default_factory=dict)

    def history_for(self, camera: str) -> dict:
        return {"days": 30, "recordAudio": True, **self.history_settings.get(camera, {})}

    def set_history(self, camera: str, days: int, record_audio: bool) -> None:
        if self.path is None:
            raise RuntimeError("Recorder settings file is unavailable")
        data = json.loads(self.path.read_text())
        updated = dict(data.get("history_settings", {}))
        updated[camera] = {"days": days, "recordAudio": record_audio}
        data["history_settings"] = updated
        temporary = self.path.with_suffix(self.path.suffix + ".tmp")
        with os.fdopen(os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as file:
            json.dump(data, file, indent=2)
        os.replace(temporary, self.path)
        self.history_settings[camera] = updated[camera]

    def directory_for(self, camera: str) -> Path:
        configured = self.camera_output_dirs.get(camera)
        if configured is not None:
            return configured
        if not self.separate_camera_dirs:
            return self.output_dir
        name = self.cameras.get(camera, camera).lower()
        if any(value in name for value in ("door", "bell", "двер", "дзвін")):
            folder = "doorbell"
        elif any(value in name for value in ("living", "hall", "зал")):
            folder = "living-room"
        else:
            slug = re.sub(r"[^a-z0-9]+", "-", name).strip("-") or "camera"
            folder = f"{slug}-{hashlib.sha256(camera.encode()).hexdigest()[:8]}"
        return self.output_dir / folder

    def all_directories(self) -> set[Path]:
        return {self.output_dir, *(self.directory_for(camera) for camera in self.cameras),
                *self.camera_output_dirs.values(), *self.archive_dirs}

    def set_directory(self, camera: str, directory: Path) -> None:
        if self.path is None:
            raise RuntimeError("Recorder settings file is unavailable")
        previous = self.directory_for(camera)
        data = json.loads(self.path.read_text())
        updated = dict(data.get("camera_output_dirs", {}))
        updated[camera] = str(directory)
        archives = list(data.get("archive_dirs", []))
        if previous != directory and previous != self.output_dir and str(previous) not in archives:
            archives.append(str(previous))
        data["camera_output_dirs"] = updated
        data["archive_dirs"] = archives
        temporary = self.path.with_suffix(self.path.suffix + ".tmp")
        with os.fdopen(os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as file:
            json.dump(data, file, indent=2)
        os.replace(temporary, self.path)
        self.camera_output_dirs[camera] = directory
        self.archive_dirs[:] = [Path(value).expanduser().resolve() for value in archives]

    @classmethod
    def load(cls, path: Path) -> Config:
        data = json.loads(path.read_text())
        return cls(
            account=data["account"],
            client_id=data["client_id"],
            cameras=data["cameras"],
            output_dir=Path(data["output_dir"]).expanduser().resolve(),
            api_token=data["api_token"],
            use_kcp=bool(data.get("use_kcp", False)),
            path=path,
            camera_output_dirs={camera: Path(directory).expanduser().resolve()
                                for camera, directory in data.get("camera_output_dirs", {}).items()},
            archive_dirs=[Path(directory).expanduser().resolve()
                          for directory in data.get("archive_dirs", [])],
            lan_auto_pairing=bool(data.get("lan_auto_pairing", False)),
            separate_camera_dirs=bool(data.get("separate_camera_dirs", False)),
            history_settings=data.get("history_settings", {}),
        )


def prune_history(config: Config) -> None:
    """Remove expired recorder events and their matching clips, per camera."""
    now = datetime.now(timezone.utc)
    for directory in config.all_directories():
        for metadata in directory.glob("*.json"):
            try:
                event = json.loads(metadata.read_text())
                camera = event.get("cameraId")
                if camera not in config.cameras or metadata.stem != event.get("id"):
                    continue
                started = datetime.fromisoformat(event["startedAt"].replace("Z", "+00:00"))
                if started.tzinfo is None:
                    started = started.replace(tzinfo=timezone.utc)
                days = config.history_for(camera)["days"]
                if now - started < timedelta(days=days):
                    continue
                metadata.unlink()
                (directory / f"{metadata.stem}.mp4").unlink(missing_ok=True)
                (directory / f"{metadata.stem}.jpg").unlink(missing_ok=True)
            except (OSError, ValueError, TypeError, KeyError):
                LOG.warning("Skipping invalid event file during cleanup: %s", metadata)


def _login_headers(client_id: str) -> dict[str, str]:
    return {"AppName": "LiveHome", "AppLang": "en", "AppVersion": "2.6.2",
            "SystemVersion": "MySmartDoorBell_iOS", "AppID": client_id, "OS": "2"}


def _login_rest(account: str, password: str, client_id: str) -> dict:
    signature = hashlib.md5(f"{account}/{password}{SIGN_SUFFIX}".encode()).hexdigest()
    form = urllib.parse.urlencode({"username": account, "password": password,
                                  "pushToken": "pushToken", "sign": signature, "appSn": client_id}).encode()
    request = urllib.request.Request("https://api.v2.gdxp.com/app_group/login", data=form,
                                     headers=_login_headers(client_id))
    with urllib.request.urlopen(request, timeout=20) as response:
        login = json.load(response)
    if login.get("resultCode") != 0:
        raise RuntimeError(f"Aiwit registration failed: code {login.get('resultCode')}")
    return login


def _stored_password(config: Config) -> str | None:
    supplied = os.environ.get("DOORBELL_AIWIT_PASSWORD")
    if supplied:
        return supplied
    if sys.platform != "darwin":
        return None
    result = subprocess.run(["security", "find-generic-password", "-a", config.account,
                             "-s", KEYCHAIN_SERVICE, "-w"], capture_output=True, text=True, timeout=15)
    return result.stdout.strip() if result.returncode == 0 else None


def refresh_registration(config: Config, *, required: bool = False) -> None:
    password = _stored_password(config)
    if not password:
        if required:
            raise RuntimeError("Aiwit password is unavailable in Keychain")
        LOG.warning("No Keychain password: event registration cannot be refreshed after another app logs in")
        return
    _login_rest(config.account, password, config.client_id)
    LOG.info("Refreshed Aiwit event registration")


class CommandSession:
    def __init__(self, config: Config, events: queue.Queue[tuple[str, str]]) -> None:
        self.config = config
        self.events = events
        self.sock: ssl.SSLSocket | None = None
        self.objects = JsonObjects()
        self.pending: dict[str, queue.Queue[dict]] = {}
        self.lock = threading.Lock()
        self.running = threading.Event()
        self.reader: threading.Thread | None = None
        self.keepalive: threading.Thread | None = None
        self.was_kicked = False
        self.socket_camera_count = 0

    def connect(self) -> None:
        # The existing Android client accepts the vendor's invalid certificate.
        context = ssl._create_unverified_context()
        plain = socket.create_connection((COMMAND_HOST, COMMAND_PORT), timeout=10)
        self.sock = context.wrap_socket(plain, server_hostname=COMMAND_HOST)
        self.sock.settimeout(2)
        self.running.set()
        self.reader = threading.Thread(target=self._read_loop, daemon=True)
        self.reader.start()
        digest = hashlib.md5((COMMAND_SECRET + self.config.client_id + "login").encode()).hexdigest()
        login = self.request("login", {
            "udid": self.config.client_id,
            "username": self.config.account,
            "pushToken": "pushToken",
            "lang": "en",
            "AppName": "LiveHome",
            "k": "0" + digest,
        })
        devices = login.get("devices") or []
        shared = [item["udid"] for item in devices
                  if isinstance(item, dict) and item.get("udid") in self.config.cameras]
        self.socket_camera_count = len(shared)
        LOG.info("Socket login lists %d device(s), including %d configured camera(s)",
                 len(devices), len(shared))
        with self.lock:
            self._send({"cmd": "devices-state", "udid": self.config.client_id})
            for camera in shared:
                self._send({"cmd": "wakeup", "udid": self.config.client_id, "peer": camera})
        self.keepalive = threading.Thread(target=self._keepalive_loop, daemon=True)
        self.keepalive.start()

    def _keepalive_loop(self) -> None:
        while self.running.is_set():
            try:
                for camera in self.config.cameras:
                    self.ping(camera)
            except Exception:
                LOG.exception("Could not send command keepalive")
                self.running.clear()
                return
            for _ in range(100):
                if not self.running.is_set():
                    return
                time.sleep(0.1)

    def request(self, command: str, fields: dict, timeout: float = 15) -> dict:
        response_queue: queue.Queue[dict] = queue.Queue(maxsize=1)
        with self.lock:
            if command in self.pending:
                raise RuntimeError(f"Concurrent {command} requests")
            self.pending[command] = response_queue
            self._send({"cmd": command, **fields})
        try:
            response = response_queue.get(timeout=timeout)
            if response.get("err_no") != 0:
                raise RuntimeError(f"{command} failed: {response.get('err_no')}")
            return response
        finally:
            with self.lock:
                self.pending.pop(command, None)

    def _send(self, message: dict) -> None:
        if self.sock is None:
            raise ConnectionError("Not connected")
        self.sock.sendall(json.dumps(message, separators=(",", ":")).encode())

    def _read_loop(self) -> None:
        while self.running.is_set():
            try:
                assert self.sock is not None
                chunk = self.sock.recv(65536)
                if not chunk:
                    raise ConnectionError("Vendor command socket closed")
                for message in self.objects.feed(chunk):
                    command = message.get("cmd")
                    if command == "heartbeat":
                        if "sn" in message:
                            with self.lock:
                                self._send({"cmd": "heartbeat", "udid": self.config.client_id, "sn": message["sn"]})
                        continue
                    if command == "kickout-app":
                        LOG.warning("Vendor moved the active session to another app")
                        self.was_kicked = True
                        self.running.clear()
                        return
                    with self.lock:
                        pending = self.pending.get(command)
                    if pending is not None:
                        pending.put_nowait(message)
                    event_type = event_type_from_message(message)
                    if event_type is not None:
                        camera = next((value for value in (message.get("udid"), message.get("peer"))
                                       if value in self.config.cameras), None)
                        if camera is None and len(self.config.cameras) == 1:
                            camera = next(iter(self.config.cameras))
                        if camera is not None:
                            self.events.put_realtime((event_type, camera))
                            LOG.info("Received %s event from %s (cmd=%s)", event_type, camera, command)
                    elif pending is None and command in ("device-state", "device-heartbeat"):
                        safe = {key: value for key, value in message.items()
                                if key not in ("k", "pk", "udid", "peer", "account", "username", "ip")
                                and isinstance(value, (str, int, float, bool, type(None)))}
                        LOG.info("Vendor device message: %s", safe)
                    elif pending is None and command == "devices-state":
                        listed = message.get("devices") or []
                        LOG.info("Socket device state lists %d device(s)", len(listed))
                    elif pending is None and command == "device-properties":
                        properties = message.get("properties") or message
                        if isinstance(properties, dict):
                            safe = {key: properties.get(key) for key in ("PIR", "motion_enable", "nn_label", "nn_sens") if key in properties}
                            LOG.info("Camera motion settings: %s", safe)
                    elif pending is None and command not in ("ping", "login"):
                        LOG.info("Unrecognized vendor command: %s", command)
            except socket.timeout:
                continue
            except Exception:
                if self.running.is_set():
                    LOG.exception("Command connection lost")
                self.running.clear()

    def ping(self, camera: str) -> None:
        with self.lock:
            self._send({"cmd": "ping", "udid": self.config.client_id, "account": self.config.account, "peer": camera})

    def close(self) -> None:
        self.running.clear()
        if self.sock is not None:
            self.sock.close()
            self.sock = None


class NalAssembler:
    def __init__(self) -> None:
        self.fragment = bytearray()
        self.fragment_active = False

    def feed(self, packet: bytes, key: bytes) -> tuple[str, list[bytes]] | None:
        if len(packet) <= 12:
            return None
        kind = packet[1] & 0x7f
        if kind not in (96, 100):
            return None
        encrypted = packet[12:]
        if not encrypted or len(encrypted) % 16:
            return None
        plain_length = struct.unpack_from("<I", packet, 8)[0]
        payload = AES.new(key, AES.MODE_CBC, iv=key).decrypt(encrypted)
        if plain_length <= len(payload):
            payload = payload[:plain_length]
        if not payload:
            return None
        if kind == 96:
            return "h264", self._h264(payload)
        return "hevc", self._hevc(payload)

    def _h264(self, payload: bytes) -> list[bytes]:
        kind = payload[0] & 0x1f
        if kind == 28:
            if len(payload) < 3:
                return []
            flags = payload[1]
            if flags & 0x80:
                self.fragment = bytearray([payload[0] & 0xe0 | flags & 0x1f])
                self.fragment_active = True
            if not self.fragment_active:
                return []
            self.fragment.extend(payload[2:])
            if flags & 0x40:
                self.fragment_active = False
                return [bytes(self.fragment)]
            return []
        if kind == 24:
            units = []
            offset = 1
            while offset + 2 <= len(payload):
                size = struct.unpack_from(">H", payload, offset)[0]
                offset += 2
                if size == 0 or offset + size > len(payload):
                    break
                units.append(payload[offset:offset + size])
                offset += size
            return units
        return [payload]

    def _hevc(self, payload: bytes) -> list[bytes]:
        if len(payload) < 2:
            return []
        if (payload[0] & 0x7e) >> 1 == 49:
            if len(payload) < 4:
                return []
            flags = payload[2]
            if flags & 0x80:
                self.fragment = bytearray([(payload[0] & 0x81) | ((flags & 0x3f) << 1), payload[1]])
                self.fragment_active = True
            if not self.fragment_active:
                return []
            self.fragment.extend(payload[3:])
            if flags & 0x40:
                self.fragment_active = False
                return [bytes(self.fragment)]
            return []
        return [payload]


class Clip:
    def __init__(self, config: Config, camera: str, event_type: str, preview: dict) -> None:
        key = preview.get("pk", "").encode()
        if len(key) != 16:
            raise ValueError("Camera did not return a 16-byte preview key")
        self.key = key
        self.host = preview["ip"]
        self.video_port = int(preview["video_port"])
        self.audio_port = int(preview.get("audio_port") or 0)
        self.speak_port = int(preview.get("speak_port") or 0)
        self.config = config
        self.camera = camera
        self.event_type = event_type
        self.assembler = NalAssembler()
        self.started_at = utc_now()
        self.stamp = datetime.now().strftime("%Y%m%d_%H%M%S")
        self.base = config.directory_for(camera) / f"{self.stamp}_{event_type}_{camera.replace('/', '_')}_{uuid.uuid4().hex[:8]}"

    def _sync(self, udp: socket.socket, address: tuple[str, int], source: int) -> None:
        digest = hashlib.md5((COMMAND_SECRET + self.config.client_id + "sync").encode()).hexdigest()
        body = {"cmd": "sync", "udid": self.config.client_id, "peer": self.camera, "ad_type": "udp", "from": source, "k": "0" + digest}
        if self.config.use_kcp:
            body["kcp_enable"] = 1
        udp.sendto(mask(json.dumps(body, separators=(",", ":")).encode()), address)

    def record(self, seconds: int = CLIP_SECONDS, first_packet_timeout: int | None = None) -> Path | None:
        self.base.parent.mkdir(parents=True, exist_ok=True)
        raw_path = self.base.with_suffix(".raw")
        audio_path = self.base.with_suffix(".aac")
        record_audio = self.config.history_for(self.camera)["recordAudio"]
        codec = None
        count = 0
        picture_count = 0
        first_picture_at = None
        last_picture_at = None
        udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        udp.settimeout(0.5)
        auxiliary = threading.Event()
        auxiliary_threads = []
        for port, source in ((self.audio_port, 2), (self.speak_port, 0)):
            if port <= 0:
                continue
            worker = threading.Thread(target=self._auxiliary_loop,
                                      args=(port, source, auxiliary, audio_path if source == 2 and record_audio else None),
                                      daemon=True)
            worker.start()
            auxiliary_threads.append(worker)
        address = (self.host, self.video_port)
        last_sync = 0.0
        end = time.monotonic() + seconds
        first_packet_deadline = time.monotonic() + first_packet_timeout if first_packet_timeout else None
        try:
            with raw_path.open("wb") as raw:
                while time.monotonic() < end:
                    if first_packet_deadline is not None and count == 0 and time.monotonic() >= first_packet_deadline:
                        break
                    now = time.monotonic()
                    if now - last_sync >= 2:
                        self._sync(udp, address, 1)
                        last_sync = now
                    try:
                        packet, _ = udp.recvfrom(65536)
                    except socket.timeout:
                        continue
                    decoded = self.assembler.feed(unmask(packet), self.key)
                    if decoded is None:
                        continue
                    next_codec, units = decoded
                    if codec is None:
                        codec = next_codec
                    if codec != next_codec:
                        continue
                    for unit in units:
                        raw.write(b"\x00\x00\x00\x01" + unit)
                        count += 1
                        nal_type = (unit[0] & 0x1f) if codec == "h264" else ((unit[0] & 0x7e) >> 1)
                        if (codec == "h264" and 1 <= nal_type <= 5) or (codec == "hevc" and nal_type <= 31):
                            picture_count += 1
                            last_picture_at = time.monotonic()
                            if first_picture_at is None:
                                first_picture_at = last_picture_at
        finally:
            auxiliary.set()
            for worker in auxiliary_threads:
                worker.join(timeout=1)
            udp.close()
        if not count or codec is None:
            raw_path.unlink(missing_ok=True)
            audio_path.unlink(missing_ok=True)
            LOG.warning("No video packets for %s", self.camera)
            self._write_metadata(seconds, None, "no_video")
            return None
        elementary = self.base.with_suffix(".h264" if codec == "h264" else ".h265")
        raw_path.replace(elementary)
        output = self.base.with_suffix(".mp4")
        video_seconds = (last_picture_at - first_picture_at) if first_picture_at is not None and last_picture_at is not None else 0
        frame_rate = max(1.0, min(60.0, (picture_count - 1) / video_seconds)) if video_seconds > 0 and picture_count > 1 else 15.0
        command = [ffmpeg_executable(), "-hide_banner", "-loglevel", "error", "-y", "-fflags", "+genpts", "-r", f"{frame_rate:.3f}", "-f", codec, "-i", str(elementary)]
        has_audio = audio_path.is_file() and audio_path.stat().st_size > 0
        if has_audio:
            command += ["-f", "aac", "-i", str(audio_path), "-map", "0:v:0", "-map", "1:a:0", "-c:a", "copy"]
        command += ["-c:v", "copy", "-movflags", "+faststart", str(output)]
        result = subprocess.run(command, capture_output=True, text=True, timeout=120)
        if result.returncode and has_audio:
            LOG.warning("Audio mux failed; keeping the video clip: %s", result.stderr[-500:])
            video_only = [ffmpeg_executable(), "-hide_banner", "-loglevel", "error", "-y", "-fflags", "+genpts", "-r", f"{frame_rate:.3f}", "-f", codec, "-i", str(elementary), "-c:v", "copy", "-movflags", "+faststart", str(output)]
            result = subprocess.run(video_only, capture_output=True, text=True, timeout=120)
        audio_path.unlink(missing_ok=True)
        if result.returncode or not output.exists() or output.stat().st_size == 0:
            output.unlink(missing_ok=True)
            LOG.error("MP4 conversion failed: %s; raw stream: %s", result.stderr[-1000:], elementary)
            self._write_metadata(seconds, None, "conversion_failed")
            return None
        elementary.unlink()
        self._write_metadata(round(video_seconds) if video_seconds > 0 else seconds, output, "ready")
        LOG.info("Saved %s (%d NAL units)", output, count)
        return output

    def _auxiliary_loop(self, port: int, source: int, stop: threading.Event, audio_path: Path | None = None) -> None:
        udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        udp.settimeout(0.5)
        destination = (self.host, port)
        audio_file = audio_path.open("wb") if audio_path is not None else None
        try:
            while not stop.is_set():
                if source == 2:
                    self._sync(udp, destination, source)
                else:
                    body = {"cmd": "rdsession-heartbeat", "udid": self.config.client_id, "peer": self.camera, "ad_type": "udp", "net_mode": 1, "speed": 0, "packet_loss": 0}
                    udp.sendto(mask(json.dumps(body, separators=(",", ":")).encode()), destination)
                deadline = time.monotonic() + (2 if source == 2 else 5)
                while time.monotonic() < deadline and not stop.is_set():
                    try:
                        packet, _ = udp.recvfrom(2048)
                        if audio_file is not None:
                            frame = self._audio_frame(packet)
                            if frame is not None:
                                audio_file.write(frame)
                    except socket.timeout:
                        pass
        finally:
            if audio_file is not None:
                audio_file.close()
            udp.close()

    def _audio_frame(self, packet: bytes) -> bytes | None:
        if len(packet) <= 12 or packet[0] != 0x80 or packet[1] & 0x7f != 97:
            return None
        encrypted = packet[12:]
        if not encrypted or len(encrypted) % 16:
            return None
        length = struct.unpack_from("<I", packet, 8)[0]
        if length < 7 or length > len(encrypted):
            return None
        try:
            frame = AES.new(self.key, AES.MODE_CBC, iv=self.key).decrypt(encrypted)[:length]
            if frame[:1] != b"\xff" or frame[1] & 0xf0 != 0xf0:
                return None
            frame_length = ((frame[3] & 3) << 11) | (frame[4] << 3) | ((frame[5] & 0xe0) >> 5)
            return frame[:frame_length] if 7 <= frame_length <= length else None
        except (ValueError, IndexError):
            return None

    def _write_metadata(self, seconds: int, output: Path | None, status: str) -> None:
        metadata = {"id": self.base.name, "cameraId": self.camera, "cameraName": self.config.cameras.get(self.camera, self.camera), "type": self.event_type, "startedAt": self.started_at, "durationSeconds": seconds, "videoPath": str(output) if output else None, "status": status}
        self.base.with_suffix(".json").write_text(json.dumps(metadata, indent=2))


def start_viewer(config: Config, host: str, port: int, trigger_events: queue.Queue[tuple[str, str]] | None = None,
                 pushes: PushNotifications | None = None) -> ThreadingHTTPServer:
    token = config.api_token
    pushes = pushes or PushNotifications((config.path or config.output_dir / "recorder.json").with_name("push_devices.json"), config.cameras)
    directory_lock = threading.Lock()
    pair_lock = threading.Lock()
    pair_state: dict[str, object] = {"code": None, "expires": 0.0, "attempts": 0}

    class Handler(BaseHTTPRequestHandler):
        def _authorized(self) -> bool:
            supplied = self.headers.get("Authorization", "").removeprefix("Bearer ")
            if hmac.compare_digest(supplied, token):
                return True
            self._reply(401, "text/plain", b"Unauthorized")
            return False

        def do_POST(self) -> None:
            route = urllib.parse.urlsplit(self.path).path
            if route == "/push-devices":
                if not self._authorized():
                    return
                try:
                    length = int(self.headers.get("Content-Length", "0"))
                    if length <= 0 or length > 8192:
                        raise ValueError
                    payload = json.loads(self.rfile.read(length))
                    pushes.register(payload["deviceId"], payload["fid"], payload["cameraIds"])
                except (ValueError, KeyError, TypeError):
                    self._reply(400, "text/plain", b"Invalid push registration")
                    return
                self._reply(200, "application/json", b'{"registered":true}')
                return
            if route == "/pair":
                try:
                    length = int(self.headers.get("Content-Length", "0"))
                    if length <= 0 or length > 128:
                        raise ValueError
                    supplied = json.loads(self.rfile.read(length))["code"]
                    if not isinstance(supplied, str) or len(supplied) != 8 or not supplied.isdecimal():
                        raise ValueError
                except (ValueError, KeyError, TypeError):
                    self._reply(400, "text/plain", b"Invalid pairing code")
                    return
                with pair_lock:
                    valid = (pair_state["code"] is not None
                             and time.monotonic() < pair_state["expires"]
                             and pair_state["attempts"] < 5
                             and hmac.compare_digest(supplied, pair_state["code"]))
                    if valid:
                        pair_state["code"] = None
                    elif pair_state["code"] is not None:
                        pair_state["attempts"] += 1
                if not valid:
                    self._reply(403, "text/plain", b"Pairing code expired or incorrect")
                    return
                self._reply(200, "application/json", json.dumps({"apiToken": token}).encode())
                return
            if route != "/trigger":
                self._reply(404, "text/plain", b"Not found")
                return
            if not self._authorized():
                return
            try:
                length = int(self.headers.get("Content-Length", "0"))
                if length <= 0 or length > 4096:
                    raise ValueError
                data = json.loads(self.rfile.read(length))
                event_type = data["type"]
                camera = data.get("cameraId")
                if not camera and len(config.cameras) == 1:
                    camera = next(iter(config.cameras))
                if event_type not in ("ring", "motion", "phone", "probe") or camera not in config.cameras:
                    raise ValueError
            except (ValueError, KeyError, TypeError):
                self._reply(400, "text/plain", b"Invalid event")
                return
            if trigger_events is None:
                self._reply(503, "text/plain", b"Recording unavailable")
                return
            trigger_events.put((event_type, camera))
            LOG.info("Received local %s trigger for %s", event_type, camera)
            self._reply(202, "application/json", b'{"queued":true}')

        def do_DELETE(self) -> None:
            route = urllib.parse.urlsplit(self.path).path
            if not route.startswith("/push-devices/"):
                self._reply(404, "text/plain", b"Not found")
                return
            if not self._authorized():
                return
            pushes.unregister(urllib.parse.unquote(route.removeprefix("/push-devices/")))
            self._reply(200, "application/json", b'{"registered":false}')

        def do_PUT(self) -> None:
            route = urllib.parse.urlsplit(self.path).path
            if route.startswith("/history-settings/"):
                if not self._authorized():
                    return
                camera = urllib.parse.unquote(route.removeprefix("/history-settings/"))
                if camera not in config.cameras:
                    self._reply(404, "text/plain", b"Camera not found")
                    return
                try:
                    length = int(self.headers.get("Content-Length", "0"))
                    if length <= 0 or length > 4096:
                        raise ValueError
                    payload = json.loads(self.rfile.read(length))
                    days, record_audio = payload["days"], payload["recordAudio"]
                    if type(days) is not int or not 1 <= days <= 365 or type(record_audio) is not bool:
                        raise ValueError
                    with directory_lock:
                        config.set_history(camera, days, record_audio)
                        prune_history(config)
                except (ValueError, KeyError, TypeError, OSError, RuntimeError):
                    self._reply(400, "text/plain", b"Invalid history settings")
                    return
                self._reply(200, "application/json", json.dumps(config.history_for(camera)).encode())
                return
            if not route.startswith("/camera-settings/"):
                self._reply(404, "text/plain", b"Not found")
                return
            if not self._authorized():
                return
            camera = urllib.parse.unquote(route.removeprefix("/camera-settings/"))
            if camera not in config.cameras:
                self._reply(404, "text/plain", b"Camera not found")
                return
            try:
                length = int(self.headers.get("Content-Length", "0"))
                if length <= 0 or length > 4096:
                    raise ValueError
                payload = json.loads(self.rfile.read(length))
                raw_directory = payload["outputDir"]
                if not isinstance(raw_directory, str) or not raw_directory.startswith("/"):
                    raise ValueError
                directory = Path(raw_directory).resolve()
                directory.mkdir(parents=True, exist_ok=True)
                probe = directory / f".doorbell-write-{uuid.uuid4().hex}"
                with probe.open("x"):
                    pass
                probe.unlink()
                with directory_lock:
                    config.set_directory(camera, directory)
            except (ValueError, KeyError, TypeError, OSError, RuntimeError) as error:
                self._reply(400, "text/plain", str(error).encode())
                return
            self._reply(200, "application/json", json.dumps({"cameraId": camera, "outputDir": str(directory)}).encode())

        def do_GET(self) -> None:
            route = urllib.parse.urlsplit(self.path).path
            if route == "/auto-setup":
                address = ipaddress.ip_address(self.client_address[0])
                local_address = ipaddress.ip_address(self.connection.getsockname()[0])
                prefix = 24 if local_address.version == 4 else 64
                same_lan = (address.is_loopback or
                            address in ipaddress.ip_network(f"{local_address}/{prefix}", strict=False))
                if not config.lan_auto_pairing or not same_lan:
                    self._reply(403, "text/plain", b"LAN auto setup is unavailable")
                    return
                body = json.dumps({"apiToken": token,
                                   "cameras": [{"cameraId": camera,
                                                "outputDir": str(config.directory_for(camera))}
                                               for camera in config.cameras]}).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Cache-Control", "no-store")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return
            if route == "/pair":
                if self.client_address[0] not in ("127.0.0.1", "::1"):
                    self._reply(403, "text/plain", b"Open this page on HomeDroid")
                    return
                with pair_lock:
                    code = f"{secrets.randbelow(100000000):08d}"
                    pair_state.update(code=code, expires=time.monotonic() + 300, attempts=0)
                page = ("<!doctype html><html lang='uk'><meta name='viewport' content='width=device-width,initial-scale=1'>"
                        "<title>Doorbell</title><body style='font:20px sans-serif;max-width:32em;margin:3em auto;padding:1em'>"
                        "<h1>Підключення Doorbell</h1><p>Введіть цей одноразовий код у налаштуваннях камери в застосунку Doorbell:</p>"
                        f"<strong style='font-size:2.5em;letter-spacing:.1em'>{code}</strong>"
                        "<p>Код діє 5 хвилин і лише один раз. Якщо час минув, оновіть цю сторінку.</p></body></html>")
                self._reply(200, "text/html; charset=utf-8", page.encode())
                return
            if route == "/":
                page = (Path(__file__).parent / "viewer.html").read_bytes()
                self._reply(200, "text/html; charset=utf-8", page)
                return
            if not self._authorized():
                return
            if route == "/camera-settings":
                cameras = [{"cameraId": camera, "cameraName": name,
                            "outputDir": str(config.directory_for(camera))}
                           for camera, name in config.cameras.items()]
                self._reply(200, "application/json", json.dumps(cameras).encode())
                return
            if route.startswith("/history-settings/"):
                camera = urllib.parse.unquote(route.removeprefix("/history-settings/"))
                if camera not in config.cameras:
                    self._reply(404, "text/plain", b"Camera not found")
                    return
                self._reply(200, "application/json", json.dumps(config.history_for(camera)).encode())
                return
            if route == "/events":
                with directory_lock:
                    prune_history(config)
                selected_camera = urllib.parse.parse_qs(urllib.parse.urlsplit(self.path).query).get("cameraId", [None])[0]
                events = []
                paths = (path for directory in config.all_directories() for path in directory.glob("*.json"))
                for path in paths:
                    try:
                        data = json.loads(path.read_text())
                        if selected_camera is not None and data.get("cameraId") != selected_camera:
                            continue
                        if data.get("videoPath"):
                            data["videoPath"] = f"/video/{data['id']}"
                            data["thumbnailPath"] = f"/thumbnail/{data['id']}"
                        events.append(data)
                    except (OSError, ValueError):
                        LOG.warning("Skipping invalid event file: %s", path)
                events.sort(key=lambda event: event.get("startedAt", ""), reverse=True)
                self._reply(200, "application/json", json.dumps(events).encode())
                return
            if route.startswith("/video/"):
                event_id = route.removeprefix("/video/")
                if not event_id or any(ch not in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-" for ch in event_id):
                    self._reply(400, "text/plain", b"Invalid event ID")
                    return
                path = next((directory / f"{event_id}.mp4" for directory in config.all_directories()
                             if (directory / f"{event_id}.mp4").is_file()), None)
                if path is None:
                    self._reply(404, "text/plain", b"Video not found")
                    return
                size = path.stat().st_size
                start, end = 0, size - 1
                requested = self.headers.get("Range", "")
                if requested.startswith("bytes="):
                    try:
                        first, last = requested[6:].split("-", 1)
                        start = int(first) if first else max(0, size - int(last))
                        end = int(last) if first and last else size - 1
                        if start > end or start >= size:
                            raise ValueError
                        end = min(end, size - 1)
                    except ValueError:
                        self._reply(416, "text/plain", b"Invalid range")
                        return
                self.send_response(206 if requested else 200)
                self.send_header("Content-Type", "video/mp4")
                self.send_header("Accept-Ranges", "bytes")
                self.send_header("Content-Length", str(end - start + 1))
                if requested:
                    self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
                self.end_headers()
                try:
                    with path.open("rb") as file:
                        file.seek(start)
                        left = end - start + 1
                        while left:
                            chunk = file.read(min(left, 65536))
                            if not chunk:
                                break
                            self.wfile.write(chunk)
                            left -= len(chunk)
                except (BrokenPipeError, ConnectionResetError):
                    pass
                return
            if route.startswith("/thumbnail/"):
                event_id = route.removeprefix("/thumbnail/")
                if not event_id or any(ch not in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-" for ch in event_id):
                    self._reply(400, "text/plain", b"Invalid event ID")
                    return
                video = next((directory / f"{event_id}.mp4" for directory in config.all_directories()
                              if (directory / f"{event_id}.mp4").is_file()), None)
                if video is None:
                    self._reply(404, "text/plain", b"Video not found")
                    return
                thumbnail = video.with_suffix(".jpg")
                if not thumbnail.is_file():
                    try:
                        result = subprocess.run([ffmpeg_executable(), "-hide_banner", "-loglevel", "error",
                            "-y", "-ss", "1", "-i", str(video), "-frames:v", "1", "-vf", "scale=320:-1", str(thumbnail)],
                            capture_output=True, timeout=15)
                    except (OSError, subprocess.TimeoutExpired):
                        self._reply(404, "text/plain", b"Thumbnail unavailable")
                        return
                    if result.returncode or not thumbnail.is_file():
                        self._reply(404, "text/plain", b"Thumbnail unavailable")
                        return
                self._reply(200, "image/jpeg", thumbnail.read_bytes())
                return
            self._reply(404, "text/plain", b"Not found")

        def _reply(self, status: int, content_type: str, body: bytes) -> None:
            self.send_response(status)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    server = ThreadingHTTPServer((host, port), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    LOG.info("Viewer ready at http://%s:%d", host, port)
    return server


def setup(path: Path, manual: bool = False) -> None:
    import getpass

    # Re-running setup for a shared camera account must not invalidate the
    # phone's receiver pairing or abandon recordings in the old directory.
    existing = json.loads(path.read_text()) if path.is_file() else {}
    account = input("Aiwit email: ").strip()
    client_id = "APK_" + str(uuid.uuid4())
    use_kcp = False
    if manual:
        camera = input("Camera ID (shown in the app): ").strip()
        if not camera:
            raise ValueError("Camera ID is required")
        cameras = {camera: input("Camera name [Front door]: ").strip() or "Front door"}
    else:
        password = getpass.getpass("Aiwit password (not stored): ")
        login = _login_rest(account, password, client_id)
        session = login["content"]["session_id"]
        url = f"https://api.v2.gdxp.com/app_group/list_v2/{urllib.parse.quote(session)}/{urllib.parse.quote(client_id)}"
        with urllib.request.urlopen(urllib.request.Request(url, headers=_login_headers(client_id)), timeout=20) as response:
            devices = json.load(response)
        cameras = {item["device_sn"]: item.get("alias") or item.get("name") or item["device_sn"] for item in devices["content"]["list"]}
        use_kcp = str(login["content"].get("use_kcp", "0")) == "1"
    if not cameras:
        raise RuntimeError("No cameras found")
    default_dir = existing.get("output_dir") or str(Path.home() / "Doorbell Recordings")
    output_dir = input(f"Recording directory [{default_dir}]: ").strip() or default_dir
    config = {"account": account, "client_id": client_id, "cameras": cameras,
              "output_dir": output_dir,
              "api_token": existing.get("api_token") or secrets.token_urlsafe(32),
              "use_kcp": use_kcp,
              "camera_output_dirs": existing.get("camera_output_dirs", {}),
              "archive_dirs": existing.get("archive_dirs", []),
              "history_settings": existing.get("history_settings", {})}
    config["lan_auto_pairing"] = existing.get("lan_auto_pairing", False)
    config["separate_camera_dirs"] = existing.get("separate_camera_dirs", False)
    path.parent.mkdir(parents=True, exist_ok=True)
    with os.fdopen(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as file:
        json.dump(config, file, indent=2)
    os.chmod(path, 0o600)
    print(f"Configured {len(cameras)} camera(s). Settings: {path}")


def record_event(session: CommandSession, config: Config, camera: str, event_type: str) -> bool:
    fields = {"udid": config.client_id, "peer": camera}
    failed_metadata: Path | None = None
    attempts = 2 if event_type in ("ring", "motion") else 1
    for attempt in range(attempts):
        preview = session.request("wakeup", {**fields, "flag": 1})
        session.request("preview-start", fields)
        try:
            clip = Clip(config, camera, event_type, preview)
            output = clip.record(seconds=CLIP_SECONDS if attempt == 0 else 20,
                                 first_packet_timeout=8 if attempt == 0 and attempts > 1 else None)
        finally:
            session.request("preview-finish", fields)
        if failed_metadata is not None:
            failed_metadata.unlink(missing_ok=True)
        if output is not None:
            return True
        failed_metadata = clip.base.with_suffix(".json")
        if attempt + 1 < attempts:
            LOG.warning("Retrying %s capture after the camera returned no video", event_type)
    return False


def serve_discovery(stop: threading.Event, viewer_port: int) -> None:
    udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        udp.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        udp.bind(("0.0.0.0", DISCOVERY_PORT))
        udp.settimeout(1)
        while not stop.is_set():
            try:
                message, address = udp.recvfrom(128)
            except socket.timeout:
                continue
            if message == DISCOVERY_REQUEST and ipaddress.ip_address(address[0]).is_private:
                udp.sendto(json.dumps({"service": "home-cameras", "port": viewer_port}).encode(), address)
    except OSError:
        LOG.exception("LAN discovery is unavailable")
    finally:
        udp.close()


def run(config: Config, host: str, port: int) -> None:
    events: queue.Queue[tuple[str, str]] = EventQueue()
    pushes = PushNotifications((config.path or config.output_dir / "recorder.json").with_name("push_devices.json"), config.cameras)
    server = start_viewer(config, host, port, events, pushes)
    push_queue: queue.Queue[tuple[str, str]] = queue.Queue()
    def deliver_pushes() -> None:
        while True:
            camera, event_id = push_queue.get()
            pushes.send_ring(camera, event_id)
    threading.Thread(target=deliver_pushes, name="ring-push", daemon=True).start()
    last_ring_push: dict[str, float] = {}
    stop = threading.Event()
    def clean_expired() -> None:
        while not stop.is_set():
            prune_history(config)
            stop.wait(3600)
    threading.Thread(target=clean_expired, name="history-cleanup", daemon=True).start()
    if config.lan_auto_pairing:
        threading.Thread(target=serve_discovery, args=(stop, port), daemon=True).start()
    signal.signal(signal.SIGTERM, lambda *_: stop.set())
    signal.signal(signal.SIGINT, lambda *_: stop.set())
    consecutive_kickouts = 0
    poller_thread: threading.Thread | None = None
    try:
        while not stop.is_set():
            session = CommandSession(config, events)
            connected_at = time.monotonic()
            try:
                try:
                    refresh_registration(config)
                except Exception:
                    LOG.exception("Could not refresh Aiwit registration; trying the existing socket registration")
                session.connect()
                connected_at = time.monotonic()
                if session.socket_camera_count == 0 and poller_thread is None:
                    poller_thread = threading.Thread(
                        target=CloudEventPoller(config, events).run, args=(stop,), daemon=True)
                    poller_thread.start()
                    LOG.info("Shared account has no realtime devices; polling the event index")
                LOG.info("Listening for ring and motion events from %d camera(s)", len(config.cameras))
                while not stop.is_set() and session.running.is_set():
                    try:
                        event_type, camera = events.get(timeout=1)
                    except queue.Empty:
                        continue
                    realtime = events.take_source((event_type, camera))
                    if camera not in config.cameras:
                        LOG.warning("Ignoring event for unknown camera %r", camera)
                        continue
                    if event_type == "ring" and time.monotonic() - last_ring_push.get(camera, 0) >= 2:
                        last_ring_push[camera] = time.monotonic()
                        push_queue.put((camera, uuid.uuid4().hex))
                    try:
                        if event_type == "probe":
                            session.request("wakeup", {"udid": config.client_id, "peer": camera, "flag": 1})
                            continue
                        if not record_event(session, config, camera, event_type):
                            events.mark_failed((event_type, camera), realtime)
                    except Exception:
                        events.mark_failed((event_type, camera), realtime)
                        LOG.exception("Could not record %s for %s", event_type, camera)
            except Exception:
                LOG.exception("Could not connect to vendor event service")
            finally:
                session.close()
            if session.was_kicked:
                if time.monotonic() - connected_at >= 600:
                    consecutive_kickouts = 0
                consecutive_kickouts += 1
                retry_delay = min(60 * 2 ** (consecutive_kickouts - 1), 600)
                LOG.warning("Waiting %d s before renewing the event subscription", retry_delay)
            else:
                consecutive_kickouts = 0
                retry_delay = 5
            stop.wait(retry_delay)
    finally:
        stop.set()
        if poller_thread is not None:
            poller_thread.join(timeout=2)
        server.shutdown()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("setup", "authorize", "run"))
    parser.add_argument("--config", type=Path, default=Path.home() / ".config/doorbell/recorder.json")
    parser.add_argument("--host", default="127.0.0.1", help="Viewer bind address; use 0.0.0.0 for LAN")
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--manual", action="store_true", help="Enter camera ID manually without Aiwit API login")
    args = parser.parse_args()
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    if args.command == "setup":
        setup(args.config.expanduser(), manual=args.manual)
    elif args.command == "authorize":
        if sys.platform != "darwin":
            parser.error("Keychain authorization is available on macOS only")
        config = Config.load(args.config.expanduser())
        print("macOS Keychain will prompt for the Aiwit password. It will not be stored in recorder.json.")
        subprocess.run(["security", "add-generic-password", "-a", config.account,
                        "-s", KEYCHAIN_SERVICE, "-U", "-w"], check=True)
        refresh_registration(config, required=True)
        print("Aiwit registration refreshed successfully. Restart the recorder service to apply it.")
    else:
        run(Config.load(args.config.expanduser()), args.host, args.port)


if __name__ == "__main__":
    main()
