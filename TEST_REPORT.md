# Home Cameras test report

## Automated checks

| Check | Result |
| --- | --- |
| `dart format` on changed Dart files | Passed |
| `flutter analyze` | Passed with no diagnostics |
| `flutter test` | 27 passed |
| `.venv-recorder/bin/python -m unittest discover -s local_recorder -p test_recorder.py` | 20 passed |
| `python3 -m py_compile` for changed Python code | Passed |
| `git diff --check` | Passed |
| `flutter build apk --debug --flavor dev` | Passed; `build/app/outputs/flutter-apk/app-dev-debug.apk` |
| Android install and launch | Installed and launched on Samsung SM-S936U1, API 37; process observed |

These are code and launch checks. The build did not include Firebase project
values or server credentials and does not demonstrate delivery of a live push.

## Acceptance scenarios

| IDs from request | Status | Evidence or remaining check |
| --- | --- | --- |
| T01, T03–T06, T10–T13, T22 | Code implemented; device check needed | Independent audio commands, guarded transitions, confirmed-state buttons, and cleanup are in code. Exercise repeated taps and interrupted calls on the intercom. |
| T02 | Manual test needed | Two people must speak simultaneously through the physical intercom and phone; confirm the device firmware supports this. |
| T07–T09 | Manual test needed | `SafeArea`, scrolling, and keyboard resize are implemented. Verify three-button and gesture navigation and an open keyboard on device. |
| T14, T19–T21 | Partly automated; physical test needed | Receiver tests cover event classification, registration, camera scoping, invalid registration removal, and deduplication. Press the device button and test network reconnection and two cameras on the deployed receiver. |
| T15–T18, T23 | Manual test needed after Firebase setup | Test foreground, background, terminated, locked screen, tap routing, permission denial, sound, and vibration with configured FCM/APNs and a physical device. Android user force stop is a system exception. |

No scenario requiring a physical button, two-way conversation, real Firebase
delivery, or visual system-inset inspection is marked as passed by the automated
checks alone.

## Playback and camera settings follow-up

The new seek, device settings, and zone changes were checked separately from
the earlier notification work above:

| Check | Result |
| --- | --- |
| `flutter analyze` | Passed with no diagnostics. |
| `flutter test test/features/doorbell` | 26 passed, including seek, zone encoding, property write and readback tests. |
| `flutter test` | 37 passed across the full project suite. |
| `flutter build apk --debug --flavor dev` | Passed; `build/app/outputs/flutter-apk/app-dev-debug.apk`. |
| `git diff --check` | Passed. |

The Aiwit UI and installed APK were inspected on an authenticated RMX2063.
Aiwit Motion Alert and Human Bounding Box were toggled and restored there.
On the same phone, Home Cameras loaded the camera Info and Motion Settings
values and the Device Sharing records. In Home Cameras, Motion Alert and Human
Bounding Box were each switched off and back on, with the original enabled
state visible after a server refresh. The zone editor displayed the live camera
image and saved grid. One cell was added, saved, and still present after
reopening; it was then erased and the original grid confirmed after reopening.
The current camera state was restored after these tests. A physical trigger
test, connection-loss test, and persistence across a camera restart have not
been performed. Automated tests use fake API and command clients for request
ordering, encoding, and error handling.

## Settings menu split follow-up

The camera settings navigation was split into **Connect to device**, **File
save path**, and doorbell-only **Doorbell Camera Settings** pages. For this
change, `flutter analyze` passed without diagnostics, all 26
`flutter test test/features/doorbell` tests passed, `git diff --check`
passed, and `flutter build apk --debug --flavor dev` passed. These checks do
not cover on-device navigation, keyboard layout, receiver pairing, or changing
the output directory in the new pages; those interactions remain to be
verified on a phone.

## Landscape detection zone editor

Rotating the Human Detection Zones screen to landscape expands the camera
image and 24 × 18 selection grid to the available screen area. Back, zone
enable, Delete, Reverse, Eraser, and Save remain available as overlays. The
screen restores portrait orientation and system bars when closed.

`flutter analyze`, all 26 `flutter test test/features/doorbell` tests,
`flutter build apk --debug --flavor dev`, and `git diff --check` passed.
The landscape layout and native video surface still need a visual check on a
physical device.

## Receiver history and Events layout

The receiver now stores decrypted camera AAC in new MP4 clips when **Record
sound** is enabled. Per-camera History settings default to 30 days and sound
enabled. Expired recorder event metadata and matching MP4 files are removed
from disk. The new receiver API and pruning behavior passed 22 Python tests;
`flutter analyze`, all 37 Flutter tests, and the dev APK build passed.

The Events screen was compared with Aiwit on RMX2063: video at the top, date
picker, seven-day strip, event count, and time-first cards. The updated APK
was installed on RMX2063; receiver playback, the date controls, and JPEG
previews on event cards were visible. The History tab loaded its settings
without a SocketException after the receiver address was refreshed, and the
smaller retention dropdown was checked on the phone.

The updated receiver was deployed and restarted on HomeDroid. A fresh
control recording was inspected with FFmpeg and contained H.264 video plus
AAC audio at 16 kHz, mono. Four control recordings and their matching media
were removed after verification. Android Phone capture also adds camera AAC
when available and honors the cached sound setting; a separate new Phone
capture on RMX2063 could not be verified because the camera returned no
video. Older silent clips remain silent. Physical ring capture with audio
and phone recording on a successful live session remain device checks.
