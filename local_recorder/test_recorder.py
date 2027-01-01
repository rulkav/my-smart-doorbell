import json
import re
import socket
import struct
import subprocess
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.request
from datetime import datetime, timedelta, timezone
from pathlib import Path
from unittest.mock import Mock, patch

from Crypto.Cipher import AES

from imageio_ffmpeg import get_ffmpeg_exe

from recorder import CloudEventPoller, Clip, Config, EventQueue, JsonObjects, NalAssembler, event_type_from_message, mask, prune_history, record_event, setup, start_viewer, unmask
from push_notifications import PushNotifications, UnregisteredError


def video_packet(payload: bytes, key: bytes, kind: int = 96) -> bytes:
    header = bytearray(12)
    header[1] = kind
    struct.pack_into("<I", header, 8, len(payload))
    padded = payload + bytes((-len(payload)) % 16)
    return bytes(header) + AES.new(key, AES.MODE_CBC, iv=key).encrypt(padded)


class RecorderTests(unittest.TestCase):
    def test_history_settings_delete_expired_video_from_disk(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            settings_path = root / "recorder.json"
            settings_path.write_text(json.dumps({"history_settings": {}}))
            config = Config("account", "client", {"door": "Door"}, root, "secret", path=settings_path)
            old = datetime.now(timezone.utc) - timedelta(days=11)
            recent = datetime.now(timezone.utc) - timedelta(days=2)
            for name, date in (("old", old), ("recent", recent)):
                (root / f"{name}.json").write_text(json.dumps({"id": name, "cameraId": "door", "startedAt": date.isoformat()}))
                (root / f"{name}.mp4").write_bytes(b"video")
            config.set_history("door", 10, False)
            prune_history(config)
            self.assertFalse((root / "old.json").exists())
            self.assertFalse((root / "old.mp4").exists())
            self.assertTrue((root / "recent.mp4").exists())
            self.assertEqual(json.loads(settings_path.read_text())["history_settings"]["door"],
                             {"days": 10, "recordAudio": False})

    def test_history_settings_endpoint_and_audio_frame(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            path = root / "recorder.json"
            path.write_text(json.dumps({"account": "account", "client_id": "client",
                "cameras": {"door": "Door"}, "output_dir": str(root), "api_token": "secret"}))
            config = Config.load(path)
            server = start_viewer(config, "127.0.0.1", 0)
            url = f"http://127.0.0.1:{server.server_port}/history-settings/door"
            headers = {"Authorization": "Bearer secret"}
            try:
                with urllib.request.urlopen(urllib.request.Request(url, headers=headers)) as response:
                    self.assertEqual(json.load(response), {"days": 30, "recordAudio": True})
                request = urllib.request.Request(url, data=b'{"days":10,"recordAudio":false}',
                                                 headers=headers, method="PUT")
                with urllib.request.urlopen(request) as response:
                    self.assertEqual(json.load(response), {"days": 10, "recordAudio": False})
            finally:
                server.shutdown()
                server.server_close()
            clip = Clip(config, "door", "ring", {"pk": "1234567890abcdef", "ip": "127.0.0.1", "video_port": 1})
            frame = bytes([0xff, 0xf1, 0x50, 0x80, 0x01, 0x5f, 0xfc, 1, 2, 3])
            # ADTS length is 10 bytes in this synthetic AAC packet.
            frame = frame[:3] + bytes([frame[3], 0x01, 0x5f]) + frame[6:]
            header = bytearray(12)
            header[0], header[1] = 0x80, 97
            struct.pack_into("<I", header, 8, len(frame))
            encrypted = AES.new(clip.key, AES.MODE_CBC, iv=clip.key).encrypt(frame + bytes(6))
            self.assertEqual(clip._audio_frame(bytes(header) + encrypted), frame)

    def test_push_endpoint_requires_auth_and_known_camera(self):
        with tempfile.TemporaryDirectory() as folder:
            config = Config("account", "client", {"door": "Door"}, Path(folder), "secret")
            pushes = PushNotifications(Path(folder) / "push.json", config.cameras, lambda *_: None)
            server = start_viewer(config, "127.0.0.1", 0, pushes=pushes)
            base = f"http://127.0.0.1:{server.server_port}/push-devices"
            body = json.dumps({"deviceId": "phone", "fid": "a" * 32,
                               "cameraIds": ["door"]}).encode()
            try:
                with self.assertRaises(urllib.error.HTTPError) as error:
                    urllib.request.urlopen(urllib.request.Request(base, data=body, method="POST"))
                self.assertEqual(error.exception.code, 401)
                headers = {"Authorization": "Bearer secret"}
                with urllib.request.urlopen(urllib.request.Request(base, data=body,
                        headers=headers, method="POST")) as response:
                    self.assertEqual(response.status, 200)
                self.assertIn("phone", pushes._devices)
                bad = json.dumps({"deviceId": "other", "fid": "b" * 32,
                                  "cameraIds": ["unknown"]}).encode()
                with self.assertRaises(urllib.error.HTTPError) as error:
                    urllib.request.urlopen(urllib.request.Request(base, data=bad,
                            headers=headers, method="POST"))
                self.assertEqual(error.exception.code, 400)
                with urllib.request.urlopen(urllib.request.Request(base + "/phone",
                        headers=headers, method="DELETE")) as response:
                    self.assertEqual(response.status, 200)
                self.assertNotIn("phone", pushes._devices)
            finally:
                server.shutdown()
                server.server_close()

    def test_push_registration_scopes_camera_and_survives_restart(self):
        with tempfile.TemporaryDirectory() as folder:
            delivered = []
            path = Path(folder) / "push_devices.json"
            pushes = PushNotifications(path, {"door": "Door", "hall": "Hall"},
                                        lambda token, data: delivered.append((token, data)))
            pushes.register("phone", "a" * 32, ["door"])
            restarted = PushNotifications(path, {"door": "Door", "hall": "Hall"},
                                           lambda token, data: delivered.append((token, data)))
            restarted.send_ring("hall", "event-hall")
            self.assertEqual(delivered, [])
            restarted.send_ring("door", "event-door")
            self.assertEqual(len(delivered), 1)
            self.assertEqual(delivered[0][1]["eventId"], "event-door")
            restarted.unregister("phone")
            restarted.send_ring("door", "event-later")
            self.assertEqual(len(delivered), 1)

    def test_push_rejects_unknown_camera(self):
        with tempfile.TemporaryDirectory() as folder:
            pushes = PushNotifications(Path(folder) / "push.json", {"door": "Door"})
            with self.assertRaises(ValueError):
                pushes.register("phone", "a" * 32, ["other"])

    def test_unregistered_fid_is_removed_after_delivery_failure(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "push.json"
            pushes = PushNotifications(path, {"door": "Door"},
                                        lambda *_: (_ for _ in ()).throw(UnregisteredError()))
            pushes.register("phone", "a" * 32, ["door"])
            pushes.send_ring("door", "event")
            self.assertEqual(pushes._devices, {})
            self.assertEqual(PushNotifications(path, {"door": "Door"})._devices, {})

    def test_empty_stream_stops_early_for_retry(self):
        with tempfile.TemporaryDirectory() as folder:
            config = Config("account", "client", {"camera": "Door"}, Path(folder), "secret")
            udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            udp.bind(("127.0.0.1", 0))
            try:
                clip = Clip(config, "camera", "ring", {"pk": "1234567890abcdef", "ip": "127.0.0.1", "video_port": udp.getsockname()[1]})
                started = time.monotonic()
                self.assertIsNone(clip.record(seconds=30, first_packet_timeout=1))
                self.assertLess(time.monotonic() - started, 3)
            finally:
                udp.close()

    def test_ring_capture_retries_when_camera_sends_no_video(self):
        with tempfile.TemporaryDirectory() as folder:
            config = Config("account", "client", {"camera": "Door"}, Path(folder), "secret")
            session = Mock()
            session.request.return_value = {"pk": "1234567890abcdef", "ip": "127.0.0.1", "video_port": 1}
            first = Mock()
            first.record.return_value = None
            first.base = Path(folder) / "first"
            first.base.with_suffix(".json").write_text("{}")
            second = Mock()
            second.record.return_value = Path(folder) / "second.mp4"
            with patch("recorder.Clip", side_effect=[first, second]):
                record_event(session, config, "camera", "ring")
            self.assertEqual(session.request.call_count, 6)
            self.assertFalse(first.base.with_suffix(".json").exists())

    def test_event_index_does_not_duplicate_realtime_capture(self):
        events = EventQueue()
        events.put_realtime(("motion", "camera"))
        self.assertEqual(events.get_nowait(), ("motion", "camera"))
        self.assertTrue(events.take_source(("motion", "camera")))
        events.put_index(("motion", "camera"), datetime.now(timezone.utc) + timedelta(seconds=25))
        self.assertTrue(events.empty())

    def test_event_index_retries_a_failed_realtime_capture(self):
        events = EventQueue()
        item = ("motion", "camera")
        events.put_realtime(item)
        self.assertEqual(events.get_nowait(), item)
        events.mark_failed(item, events.take_source(item))
        events.put_index(item, datetime.now(timezone.utc) + timedelta(seconds=25))
        self.assertEqual(events.get_nowait(), item)
        self.assertFalse(events.take_source(item))

    def test_event_index_baseline_and_new_motion(self):
        with tempfile.TemporaryDirectory() as folder:
            events = EventQueue()
            poller = CloudEventPoller(
                Config("account", "client", {"camera": "Door"}, Path(folder), "secret"), events)
            old = ("camera", {"fileName": "old", "type": "pir", "time": "2026-12-27 18:00:00"})
            motion = ("camera", {"fileName": "new", "type": "pir", "time": "2026-12-27 18:01:00"})
            manual = ("camera", {"fileName": "manual", "type": "wifi", "time": "2026-12-27 18:02:00"})
            poller.ingest([old])
            self.assertTrue(events.empty())
            poller.ingest([old, motion, manual])
            self.assertEqual(events.get_nowait(), ("motion", "camera"))
            poller.ingest([old, motion, manual])
            self.assertTrue(events.empty())

    def test_reconfigure_keeps_recordings_and_receiver_key(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "recorder.json"
            path.write_text(json.dumps({"output_dir": "/existing/recordings", "api_token": "existing-key"}))
            with patch("builtins.input", side_effect=["shared@example.com", "camera-2", "Door", ""]):
                setup(path, manual=True)
            data = json.loads(path.read_text())
            self.assertEqual(data["account"], "shared@example.com")
            self.assertEqual(data["cameras"], {"camera-2": "Door"})
            self.assertEqual(data["output_dir"], "/existing/recordings")
            self.assertEqual(data["api_token"], "existing-key")

    def test_vendor_wakeup_event_mapping(self):
        self.assertEqual(event_type_from_message({"cmd": "preview-start", "wakeup_type": "RING"}), "ring")
        self.assertEqual(event_type_from_message({"cmd": "wakeup", "wakeup_type": "PIR"}), "motion")
        self.assertIsNone(event_type_from_message({"cmd": "wakeup", "wakeup_type": "WIFI"}))
        events = EventQueue()
        events.put(("ring", "camera"))
        events.put(("ring", "camera"))
        self.assertEqual(events.qsize(), 1)

    def test_later_independent_ring_is_not_suppressed(self):
        events = EventQueue()
        with patch("recorder.time.monotonic", side_effect=[100, 100.5, 103]):
            events.put(("ring", "camera"))
            events.put(("ring", "camera"))
            events.put(("ring", "camera"))
        self.assertEqual(events.qsize(), 2)

    def test_camera_packets_become_playable_mp4(self):
        with tempfile.TemporaryDirectory() as folder:
            directory = Path(folder)
            raw = directory / "sample.h264"
            subprocess.run([
                get_ffmpeg_exe(), "-hide_banner", "-loglevel", "error", "-y",
                "-f", "lavfi", "-i", "testsrc=size=160x90:rate=15", "-t", "1",
                "-c:v", "libx264", "-pix_fmt", "yuv420p", "-f", "h264", str(raw),
            ], check=True)
            data = raw.read_bytes()
            units = [unit for unit in data.replace(b"\x00\x00\x00\x01", b"\x00\x00\x01").split(b"\x00\x00\x01") if unit]
            key = b"1234567890abcdef"
            packets = [mask(video_packet(unit, key)) for unit in units]
            udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            udp.bind(("127.0.0.1", 0))
            udp.settimeout(2)
            def relay():
                try:
                    _, address = udp.recvfrom(2048)
                    for packet in packets:
                        udp.sendto(packet, address)
                finally:
                    udp.close()
            worker = threading.Thread(target=relay)
            worker.start()
            config = Config("account", "client", {"camera": "Door"}, directory, "secret")
            clip = Clip(config, "camera", "ring", {"pk": key.decode(), "ip": "127.0.0.1", "video_port": udp.getsockname()[1]})
            output = clip.record(seconds=1)
            worker.join(timeout=2)
            self.assertIsNotNone(output)
            self.assertTrue(output.exists())
            self.assertGreater(output.stat().st_size, 1000)

    def test_adjacent_and_split_command_objects(self):
        reader = JsonObjects()
        self.assertEqual(reader.feed(b'{"cmd":"ring"}{"cmd":"mot'), [{"cmd": "ring"}])
        self.assertEqual(reader.feed(b'ion"}'), [{"cmd": "motion"}])

    def test_h264_single_fragment_and_stap_units(self):
        key = b"1234567890abcdef"
        assembler = NalAssembler()
        self.assertEqual(assembler.feed(video_packet(b"\x67\x42\x00", key), key), ("h264", [b"\x67\x42\x00"]))
        self.assertEqual(assembler.feed(video_packet(b"\x7c\x85hello", key), key), ("h264", []))
        self.assertEqual(assembler.feed(video_packet(b"\x7c\x45world", key), key), ("h264", [b"\x65helloworld"]))
        stap = b"\x78" + struct.pack(">H", 2) + b"\x67a" + struct.pack(">H", 2) + b"\x68b"
        self.assertEqual(assembler.feed(video_packet(stap, key), key), ("h264", [b"\x67a", b"\x68b"]))

    def test_relay_mask_round_trip(self):
        payload = b'{"cmd":"sync","peer":"camera"}'
        self.assertEqual(unmask(mask(payload)), payload)

    def test_viewer_requires_token_and_serves_range(self):
        with tempfile.TemporaryDirectory() as folder:
            directory = Path(folder)
            (directory / "event_1.json").write_text(json.dumps({
                "id": "event_1", "type": "ring", "startedAt": "2026-01-01T00:00:00Z",
                "videoPath": str(directory / "event_1.mp4"),
            }))
            (directory / "event_1.mp4").write_bytes(b"0123456789")
            (directory / "event_1.jpg").write_bytes(b"jpeg")
            config = Config("account", "client", {"camera": "Door"}, directory, "secret")
            server = start_viewer(config, "127.0.0.1", 0)
            base = f"http://127.0.0.1:{server.server_port}"
            try:
                with self.assertRaises(urllib.error.HTTPError) as error:
                    urllib.request.urlopen(base + "/events")
                self.assertEqual(error.exception.code, 401)
                request = urllib.request.Request(base + "/events", headers={"Authorization": "Bearer secret"})
                with urllib.request.urlopen(request) as response:
                    event = json.load(response)[0]
                    self.assertEqual(event["videoPath"], "/video/event_1")
                    self.assertEqual(event["thumbnailPath"], "/thumbnail/event_1")
                request = urllib.request.Request(base + "/thumbnail/event_1", headers={"Authorization": "Bearer secret"})
                with urllib.request.urlopen(request) as response:
                    self.assertEqual(response.read(), b"jpeg")
                request = urllib.request.Request(base + "/video/event_1", headers={"Authorization": "Bearer secret", "Range": "bytes=2-5"})
                with urllib.request.urlopen(request) as response:
                    self.assertEqual(response.status, 206)
                    self.assertEqual(response.read(), b"2345")
            finally:
                server.shutdown()
                server.server_close()

    def test_camera_directory_change_keeps_old_history_and_records_new_clips(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            old = root / "old"
            old.mkdir()
            new = (root / "new").resolve()
            (old / "event_1.json").write_text(json.dumps({
                "id": "event_1", "cameraId": "camera", "type": "motion",
                "startedAt": datetime.now(timezone.utc).isoformat(), "videoPath": str(old / "event_1.mp4"),
            }))
            (old / "event_1.mp4").write_bytes(b"old-video")
            path = root / "recorder.json"
            path.write_text(json.dumps({"account": "account", "client_id": "client",
                "cameras": {"camera": "Door"}, "output_dir": str(old), "api_token": "secret"}))
            config = Config.load(path)
            server = start_viewer(config, "127.0.0.1", 0)
            base = f"http://127.0.0.1:{server.server_port}"
            headers = {"Authorization": "Bearer secret"}
            try:
                request = urllib.request.Request(base + "/camera-settings/camera",
                    data=json.dumps({"outputDir": str(new)}).encode(), headers=headers, method="PUT")
                with urllib.request.urlopen(request) as response:
                    self.assertEqual(json.load(response)["outputDir"], str(new))
                self.assertEqual(config.directory_for("camera"), new)
                self.assertEqual(Config.load(path).directory_for("camera"), new)
                with urllib.request.urlopen(urllib.request.Request(base + "/events?cameraId=camera", headers=headers)) as response:
                    self.assertEqual(json.load(response)[0]["id"], "event_1")
                with urllib.request.urlopen(urllib.request.Request(base + "/video/event_1", headers=headers)) as response:
                    self.assertEqual(response.read(), b"old-video")
                clip = Clip(config, "camera", "motion", {"pk": "1234567890abcdef", "ip": "127.0.0.1", "video_port": 1})
                self.assertEqual(clip.base.parent, new)
            finally:
                server.shutdown()
                server.server_close()

    def test_pairing_code_is_single_use(self):
        with tempfile.TemporaryDirectory() as folder:
            config = Config("account", "client", {"camera": "Door"}, Path(folder), "secret")
            server = start_viewer(config, "127.0.0.1", 0)
            base = f"http://127.0.0.1:{server.server_port}"
            try:
                with urllib.request.urlopen(base + "/pair") as response:
                    code = re.search(r"<strong[^>]*>(\d{8})</strong>", response.read().decode()).group(1)
                request = urllib.request.Request(base + "/pair", data=json.dumps({"code": code}).encode(),
                    headers={"Content-Type": "application/json"}, method="POST")
                with urllib.request.urlopen(request) as response:
                    self.assertEqual(json.load(response)["apiToken"], "secret")
                with self.assertRaises(urllib.error.HTTPError) as error:
                    urllib.request.urlopen(request)
                self.assertEqual(error.exception.code, 403)
            finally:
                server.shutdown()
                server.server_close()

    def test_lan_auto_setup_and_separate_camera_folders(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            config = Config("account", "client", {"door": "Front door", "hall": "Living room",
                "other": "Garage"}, root, "secret", lan_auto_pairing=True,
                separate_camera_dirs=True)
            self.assertEqual(config.directory_for("door"), root / "doorbell")
            self.assertEqual(config.directory_for("hall"), root / "living-room")
            self.assertNotEqual(config.directory_for("other"), root)
            server = start_viewer(config, "127.0.0.1", 0)
            try:
                with urllib.request.urlopen(f"http://127.0.0.1:{server.server_port}/auto-setup") as response:
                    data = json.load(response)
                    self.assertEqual(response.headers["Cache-Control"], "no-store")
                self.assertEqual(data["apiToken"], "secret")
                self.assertEqual(len(data["cameras"]), 3)
            finally:
                server.shutdown()
                server.server_close()


if __name__ == "__main__":
    unittest.main()
