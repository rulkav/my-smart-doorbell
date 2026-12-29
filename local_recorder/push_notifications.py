"""Household receiver registration and FCM delivery for physical rings."""

import json
import logging
import os
import threading
import urllib.error
import urllib.request
import uuid
from datetime import datetime, timezone
from pathlib import Path

LOG = logging.getLogger("local_recorder.push")


class UnregisteredError(Exception):
    pass


class PushNotifications:
    def __init__(self, path: Path, cameras: dict[str, str], sender=None):
        self.path = path
        self.cameras = cameras
        self._lock = threading.Lock()
        self._devices = self._load()
        self._sender = sender

    def _load(self) -> dict:
        try:
            data = json.loads(self.path.read_text())
            return data if isinstance(data, dict) else {}
        except FileNotFoundError:
            return {}
        except (ValueError, OSError):
            LOG.warning("Push registration file could not be read")
            return {}

    def _save(self) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        temporary = self.path.with_name(self.path.name + ".tmp")
        with os.fdopen(os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as file:
            json.dump(self._devices, file)
        os.replace(temporary, self.path)

    def register(self, device_id: str, fid: str, camera_ids: list[str]) -> None:
        if (not isinstance(device_id, str) or len(device_id) > 128 or not device_id
                or not isinstance(fid, str) or not 20 <= len(fid) <= 4096
                or not isinstance(camera_ids, list) or not camera_ids
                or len(camera_ids) > len(self.cameras)
                or any(not isinstance(camera, str) or camera not in self.cameras for camera in camera_ids)):
            raise ValueError("Invalid push registration")
        with self._lock:
            for existing_id, existing in list(self._devices.items()):
                if existing_id != device_id and existing.get("fid") == fid:
                    del self._devices[existing_id]
            self._devices[device_id] = {"fid": fid, "cameraIds": sorted(set(camera_ids))}
            self._save()

    def unregister(self, device_id: str) -> None:
        with self._lock:
            self._devices.pop(device_id, None)
            self._save()

    @staticmethod
    def _firebase_sender(fid: str, data: dict[str, str]) -> None:
        import google.auth
        from google.auth.transport.requests import Request

        credentials, project = google.auth.default(
            scopes=["https://www.googleapis.com/auth/firebase.messaging"])
        project = os.environ.get("FIREBASE_PROJECT_ID") or project
        if not project:
            raise RuntimeError("Firebase project ID is not configured")
        credentials.refresh(Request())
        message = {"message": {
            "fid": fid,
            "data": data,
            "notification": {"title": data["cameraName"] or "Doorbell",
                             "body": "Someone is at your door."},
            "android": {"priority": "HIGH", "notification": {
                "channel_id": "doorbell_ring", "sound": "default",
                "default_vibrate_timings": True}},
            "apns": {"headers": {"apns-priority": "10"},
                     "payload": {"aps": {"sound": "default"}}},
        }}
        request = urllib.request.Request(
            f"https://fcm.googleapis.com/v1/projects/{project}/messages:send",
            data=json.dumps(message).encode(),
            headers={"Authorization": f"Bearer {credentials.token}",
                     "Content-Type": "application/json"},
            method="POST")
        try:
            with urllib.request.urlopen(request, timeout=15):
                pass
        except urllib.error.HTTPError as error:
            try:
                failure = json.loads(error.read())
                detail = failure.get("error", {})
                unregistered = detail.get("status") == "UNREGISTERED" or any(
                    item.get("errorCode") == "UNREGISTERED"
                    for item in detail.get("details", []) if isinstance(item, dict))
            except (ValueError, AttributeError, OSError):
                unregistered = False
            if unregistered:
                raise UnregisteredError() from error
            raise

    def send_ring(self, camera_id: str, event_id: str | None = None) -> str:
        if camera_id not in self.cameras:
            raise ValueError("Unknown camera")
        event_id = event_id or uuid.uuid4().hex
        data = {"eventId": event_id, "eventType": "ring", "cameraId": camera_id,
                "cameraName": self.cameras[camera_id],
                "timestamp": datetime.now(timezone.utc).isoformat()}
        with self._lock:
            targets = [(device_id, value["fid"]) for device_id, value in self._devices.items()
                       if camera_id in value.get("cameraIds", [])]
        sender = self._sender or self._firebase_sender
        for device_id, fid in targets:
            try:
                sender(fid, data)
                LOG.info("Ring %s delivered to registered device %s", event_id, device_id)
            except Exception as error:
                LOG.warning("Ring %s delivery to device %s failed: %s", event_id, device_id,
                            type(error).__name__)
                if type(error).__name__ in ("UnregisteredError", "SenderIdMismatchError"):
                    self.unregister(device_id)
        if not targets:
            LOG.info("Ring %s has no registered phones for camera %s", event_id, camera_id)
        return event_id
