# Local event receiver

This receiver runs on an always-on computer independently of the Flutter app.
It listens for Camtro/Aiwit ring and motion command pushes, requests a 30-second
live stream, saves an MP4 and event JSON in a chosen local directory, and serves
the recordings to the app or a local browser. Video is not uploaded by this
receiver. The camera's vendor command and relay services are still required for
signalling and live video transport.
If the camera initially sends no video, the receiver renews the live stream
once before marking the event as unavailable.
The receiver does not change the camera's own cloud setting. If Aiwit cloud
recording is enabled on the camera, the camera may still upload clips there;
this software only ensures that a separate local MP4 is saved and viewable.

For a shared Aiwit account that lists no cameras on its realtime socket, the
receiver also polls the vendor's clip index for new ring and PIR entries. This
uses only the event metadata; the MP4 is captured from the camera's live stream
and saved locally. Index entries can arrive after the event, so the first part
of a motion or ring may be absent from that fallback recording. When the camera
also sends a realtime signal, the receiver avoids a second recording for the
same indexed event.

## First setup on a Mac

From the project root:

```sh
python3 -m venv .venv-recorder
.venv-recorder/bin/pip install -r local_recorder/requirements.txt
.venv-recorder/bin/python local_recorder/recorder.py setup
.venv-recorder/bin/python local_recorder/recorder.py authorize
.venv-recorder/bin/python local_recorder/install_macos.py install
```

`setup` asks for the Aiwit email and password locally, fetches the attached
camera IDs, and asks for a recording directory. It does **not** store the
password. The resulting `~/.config/doorbell/recorder.json` contains the account,
client ID, camera IDs, output path, and a random API key. Keep this file private.
`authorize` asks for the Aiwit password again through the macOS Keychain
prompt and stores it in Keychain. The background receiver uses it to refresh
event registration when the command socket reconnects. Aiwit can replace the
active event subscription when the official mobile app signs in. In practice,
using the same account on the phone and receiver can also log the phone out.
Use a dedicated Aiwit account shared with the same camera. Sign in to the
main account on the phone, share the camera with the second account, then
repeat `setup`, `authorize`, and `install` above using the second account for
the receiver. Re-running `setup` retains the existing recording directory and
receiver API key, so the phone's receiver settings do not need to change.
Verify that `setup` lists the shared camera before starting the service.
On Linux, provide the password to the service as the
`DOORBELL_AIWIT_PASSWORD` environment variable using your service manager's
secret mechanism.
If device lookup is unavailable, run `recorder.py setup --manual` instead;
it asks for the Aiwit email and the camera ID shown in the phone app and does
not need the password. The vendor command service must still be reachable
for event notifications and live video.

The launchd service starts at user login, stays running after the phone app
closes, and restarts after failures. The Mac must remain awake and connected to
the network. The app need not be running. To check it:

```sh
.venv-recorder/bin/python local_recorder/install_macos.py status
tail -f ~/Library/Logs/DoorbellRecorder.log
```

Find the Mac's current LAN address with `ipconfig getifaddr en0` or
`ipconfig getifaddr en1`, depending on the active interface. In the app,
open **Cameras → Recording settings → Front doorbell** and enter
`http://<Mac LAN address>:8765` and the `api_token` from the config file. The
address can change when the Mac reconnects to Wi-Fi. You can also open the
same URL in a browser and enter the key there. LAN HTTP should only be used
on a trusted local network.

## Move to another computer or server

Copy `recorder.json` securely to the new host, install the Python dependencies,
change `output_dir` to the new location, and run:

```sh
python local_recorder/recorder.py run --config /path/to/recorder.json --host 0.0.0.0
```

Run it with that host's service manager (systemd on Linux, launchd on macOS),
then update the receiver URL in the app. Existing MP4 and JSON files can be
copied to the new `output_dir` to preserve the history. Keep the API key and
recording port behind a trusted LAN or a private network tunnel.
On a new Mac, run `authorize` again to add the Aiwit password to that Mac's
Keychain, then run `install_macos.py install` to create its launchd service.
The Keychain entry is not included when you copy `recorder.json`.

The receiver recognizes `wakeup_type=RING` and `wakeup_type=PIR` on the
vendor's realtime socket. A physical ring and motion test is still needed
after setup before relying on unattended recording.

## Ring push setup

The receiver sends notifications only for accepted `ring` events, including
physical `RING` and ring entries from the vendor clip index. It does not alert
for PIR, motion, probe, or phone recording triggers. A two-second per-camera
window suppresses adjacent duplicate rings; an independently detected later
press gets a new event ID. Notification dispatch starts before clip recording.
The command socket reconnects after errors, and the existing clip-index poller
is used if a shared account has no realtime cameras. Test the actual button on
the deployed intercom because vendor behavior and firmware may differ.

1. Set up a Firebase project with Cloud Messaging enabled. Register the Android
   application IDs used by this project: `com.appcraft.smartdoorbell1.dev` for
   `dev` and `com.appcraft.smartdoorbell1` for `prod`. For iOS, register its
   bundle ID and configure APNs credentials and push capability in Apple and
   Firebase. The iOS path has not been tested on a device.
2. Supply the Firebase client `apiKey`, `appId`, `messagingSenderId`, and
   `projectId` to the Flutter build as `FIREBASE_API_KEY`, `FIREBASE_APP_ID`,
   `FIREBASE_SENDER_ID`, and `FIREBASE_PROJECT_ID` using a private
   `--dart-define-from-file` JSON file or equivalent. For example:

   ```sh
   flutter build apk --debug --flavor dev --dart-define-from-file=/private/path/firebase-dev.json
   ```

   The file should contain those four `FIREBASE_...` keys and their values
   from the Firebase project. Do not commit it. If any value is absent, ring
   push initialization is skipped while camera preview and recording continue.
3. Install `local_recorder/requirements.txt` on the always-on receiver. Provide
   [Application Default Credentials](https://cloud.google.com/docs/authentication/provide-credentials-adc)
   for a server identity permitted to send FCM messages, and set
   `FIREBASE_PROJECT_ID` in the receiver service environment if the credentials
   do not resolve the project. Keep credential files on the server, outside
   the application and Git. Ensure the receiver can make outbound HTTPS
   requests to `fcm.googleapis.com`.
4. In each phone's camera recording settings, configure the receiver URL and
   API key, sign in to the Aiwit account with access to that camera, and grant
   notification permission. The app registers its Firebase installation ID
   with `POST /push-devices`; it updates registration on resume and identifier
   rotation. The receiver stores registrations in `push_devices.json` next to
   `recorder.json`. Its `POST /push-devices` and
   `DELETE /push-devices/{deviceId}` endpoints require the receiver bearer key.
   The Android `doorbell_ring` notification channel uses high importance,
   default sound, and vibration, subject to system settings. Tapping an alert
   rechecks the signed-in camera catalog before opening the camera; the
   microphone remains off until the user enables it.

The FCM HTTP v1 request sends to an installation ID (`message.fid`), as in
[Firebase's FID migration guide](https://firebase.google.com/docs/cloud-messaging/migrate/tokens-to-fids).
Delivery successes and error types are logged with event and local device IDs;
invalid registrations are removed. Failed sends have no durable retry queue,
so check receiver logs during initial setup. The receiver must be running and
connected when a new ring occurs. Android force stop, notification permission,
Do Not Disturb, battery policy, and network access can prevent or delay alerts.

**Access boundary:** `api_token` is one household credential for all cameras
configured on this receiver. The registration endpoint validates camera IDs
against that configuration, but does not have individual user accounts or
server-side per-user grants. Anyone holding this key can register for those
cameras. The phone restricts its own registration and alert navigation to the
signed-in Aiwit camera catalog; this is not a replacement for server access
control. Restrict receiver access to a trusted LAN or private tunnel and use
separate receiver credentials when independent authorization is required.

## Current HomeDroid receiver

The running receiver is managed by HomeDroid at `192.168.0.197:8765`. Its
configuration is `/srv/doorbell-recorder/recorder.json` inside HomeDroid's
Alpine environment. Recordings are under `/srv/home-cameras`, with the
doorbell in `/srv/home-cameras/doorbell` and each additional camera in its own
folder (for example `/srv/home-cameras/living-room`). The Mac launch agent has been disabled;
the Flutter app and Mac do not need to be open for recording.

The app's **Settings** screen lists Front doorbell and
Living room. A connected camera can have its own receiver URL, access key and
absolute recording folder on the receiver. The folder is a server path, not a
phone path. The receiver checks that it can write there and saves it in
`recorder.json`; History reads the receiver's event index. Previous folders
remain readable after changing a camera's folder. The Living room setting
becomes available once that camera is connected to the Aiwit account.
Each camera has separate **Connect to device** and **File save path** pages.
The doorbell's **Doorbell Camera Settings → History** tab controls whether new
receiver clips include camera sound and how many days (1–365) to keep them.
The default is sound on and 30 days. Expired event JSON, matching MP4 files,
and generated JPEG thumbnails are deleted from the receiver disk when the
setting changes, when Events is loaded, and during the receiver's hourly
cleanup. Events serves a JPEG preview for each available clip; previews are
generated on first request. Existing silent clips cannot gain audio
retroactively. These controls require the updated receiver to be installed
and restarted on HomeDroid.

Its HomeDroid URL and default recording
folder come from the tracked, non-secret
`assets/config/local_receiver.json`. Edit that file and rebuild the app if
the server address changes for everyone. A user can also change the URL and
folder on the phone without rebuilding. The receiver access key is the
`api_token` in `/srv/doorbell-recorder/recorder.json` on HomeDroid (also in
`~/.config/doorbell/recorder.json` on the original Mac). The app stores that
key on the phone using secure storage; do not put it in the tracked defaults
file. The receiver API key is separate from the HomeDroid deployment token.
When both phones are on the same Wi-Fi, **Find and connect Home Cameras**
discovers HomeDroid over local UDP port 8766 and fills the receiver URL, API
key, and this camera's folder in one action. The configured URL is tried if
broadcast discovery is unavailable. HomeDroid enables this only for clients
on a private LAN; set `lan_auto_pairing` to `false` in its private
`recorder.json` to disable automatic key delivery to other LAN devices.

To connect a new phone without copying the API key, open
`http://127.0.0.1:8765/pair` in a browser **on the HomeDroid phone**. On the
other phone, open the camera's recording settings page and enter the displayed
eight-digit code under **Connect without copying a key**. The key transfers
over the local network and is stored securely on the other phone. A code is
valid for five minutes and one use; the pairing page cannot be opened from
other network devices. The default HomeDroid URL and folder can be filled with
one tap on the settings page.

The HomeDroid deployment token differs from the receiver API key. It is stored
in this Mac's Keychain under service `homedroid.doorbell.deploy-token` and in a
private HomeDroid file at
`/data/data/dev.homedroid/files/etc/doorbell-deploy-token`. Another Mac with
an authorized HomeDroid SSH key can add it to its own Keychain without writing
the value to Git or displaying it in chat:

```sh
security add-generic-password -U -a doorbell-recorder \
  -s homedroid.doorbell.deploy-token \
  -w "$(ssh -p 8022 ruslanvolkhov@192.168.0.197 \
    'cat /data/data/dev.homedroid/files/etc/doorbell-deploy-token')"
```

Keep the receiver API key, Aiwit password and deployment token out of commits.
