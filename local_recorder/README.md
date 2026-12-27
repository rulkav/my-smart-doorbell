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
open **Events → Local receiver settings** and enter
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
