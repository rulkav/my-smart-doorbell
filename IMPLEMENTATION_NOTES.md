# Home Cameras implementation notes

## Causes and changes

| Area | Cause found | Change |
| --- | --- | --- |
| Talkback | `LiveVideoScreen` passed `_cameraAudioBlocked || _talkEnabled` to the native video view and blocked inbound audio when talkback started. | The speaker state alone controls `setAudioBlocked`. Talkback start and stop only affect microphone capture and the outgoing relay stream. The UI waits for native success before showing the microphone as active and ignores concurrent toggles. |
| Audio resources | Talkback capture and playback already use separate relay paths. Capture did not configure optional Android audio effects or restore communication mode around talkback. | `LiveTalkback` uses available AEC, NS, and AGC and releases them with the recorder and encoder. `LiveVideoSurface` uses `MODE_IN_COMMUNICATION` during talkback and restores the previous mode. Repeated start is guarded. |
| Control appearance | The speaker controls passed `cameraAudioBlocked` as `selected`, coloring the muted icon as active. | Both speaker controls select when playback is enabled. Microphone controls reflect successful native start or stop. |
| Save overlap | The recording settings form had a scrollable list but no system safe-area boundary. | A `SafeArea` encloses the form; Android `adjustResize` and the existing `ListView` remain in use for the keyboard. |
| Ring alerts | The receiver already classified vendor `RING` separately from `PIR`, deduplicated close events, and reconnected its command socket, but never sent a phone notification. | The receiver persists phone registrations per camera and dispatches accepted rings through FCM HTTP v1 before recording. The app registers a Firebase installation ID, creates an Android ring channel, displays foreground alerts, and handles notification taps after checking the signed-in camera catalog. |

The receiver uses the existing Aiwit command socket and optional clip-index
fallback. No vendor event API was invented. Accepted ring events receive an
`eventId`, `eventType`, `cameraId`, `cameraName`, and timestamp in the FCM data.
The app checks the camera catalog again when an alert is opened and selects the
existing doorbell route. It does not auto-enable the microphone. The receiver
stores registrations in `push_devices.json` alongside its config and removes
registrations when FCM reports them invalid.

## Dependencies and configuration

The mobile app adds `firebase_core`, `firebase_messaging`, and
`flutter_local_notifications`; Android adds core library desugaring for the
notification plugin. The receiver adds `google-auth` for server-side Google
credentials. See [local_recorder/README.md](local_recorder/README.md#ring-push-setup)
for Firebase project, build values, server credentials, access, and permission
setup. No server credential belongs in the app.

## Confirmed limits

- The repository has no Firebase project values or server Application Default Credentials. The checked debug APK therefore does not establish live push delivery.
- The receiver has one bearer API key covering all configured cameras, with no user database or server-side per-user grants. Per-user isolation requires an account and authorization model. The app checks its signed-in Aiwit catalog, but a bearer key holder can register directly with the receiver.
- The firmware's simultaneous send and receive support cannot be proven from the relay code. A two-person call on the physical intercom must confirm full duplex, echo behavior, and video continuity.
- Actual button event delivery, Android background/terminated/locked behavior, sound and vibration, three-button and gesture navigation, and keyboard behavior require device tests. iOS push needs APNs configuration and an iOS device check. User force stop and system notification restrictions remain platform limits.
- Delivery is logged and invalid registrations are pruned; failed sends are not durably retried. A receiver restart during an event may lose that push.

## Doorbell video and camera settings

The Settings screen lists connected cameras. Selecting one opens a small menu:
**Connect to device** for the receiver URL, token or pairing, and automatic
connection; **File save path** for its output directory; and, for the front
doorbell only, **Doorbell Camera Settings** for Aiwit device controls. The
first two pages keep the selected camera's receiver settings. File save path
requires a configured receiver before its Save button is enabled. The living
room entry has the receiver pages but no doorbell device controls.

The Events recording screen now listens to the video player's position and
duration. While a user drags the seek bar, the displayed position is held at
the selected time; once `seekTo` completes, it follows the actual player again.
Playback can restart at zero after reaching the end. A failed seek displays an
error and returns to the player's confirmed position.

The Aiwit 2.6.2 Android app on the connected RMX2063 showed **Info**, **Motion
Settings**, and **Device Sharing**. Motion Settings exposed Motion Detection,
Motion Alert, Ring Alert, Human Detection, Human Bounding Box, accuracy, and
Human Detection Zones. Its zone editor used a 24 × 18 grid over the camera
image. The installed APK supplied the request and command formats used below.
The camera settings service reads current values each time the screen opens,
then verifies writes with a fresh read. A failed write leaves or restores the
last confirmed UI state.

| Operation | Aiwit transport and data |
| --- | --- |
| Device information and motion properties | `GET /app_group/list_v2/{session_id}/{client_id}` and `GET /device_property/{device_sn}`; the latter contains `properties`. |
| Motion properties | Command socket `save-property`, then `set-property`, each with `udid`, `peer`, and `properties`; `POST /app_update_property` with `session_id`, `device_sn`, and changed fields. A `set-property` acknowledgement must have `err_no = 0`, followed by a matching server readback. |
| Ring and motion alerts | `GET /set_notification_v2/{session_id}/{device_sn}/{flags}`. Bit 1 is ring; bit 2 is motion. |
| Detection zones | `GET /get_detection_area/{session_id}/{device_sn}` returns `content.monitor_range`. `POST /detection_area` sends form fields `session_id`, `device_sn`, and JSON `monitor_range`; a successful response is followed by socket `set-property`. |
| Sharing list | `GET /app_group/share_record/{session_id}/{device_sn}` returns the current records. |

For the observed camera variant, `PIR` uses 0 for motion off, 2 for motion on,
and 130 for motion plus human detection. The human switch also writes
`motion_enable` where that property is exposed. `nn_label` controls the human
bounding box and `nn_sens` is an integer accuracy value from 15 to 50. The
zone object is `{enable, list, width:24, height:18}`. The 432 cells are encoded
row by row as 108 uppercase hexadecimal characters, most significant bit
first. Unsupported grid dimensions are rejected rather than converted to this
format.

The APK also contains other camera variants and sharing write endpoints. They
are not exposed as controls for this camera without a verified response and
readback path. On an authenticated RMX2063, Home Cameras read device and sharing
data, applied and restored Motion Alert and Human Bounding Box, and saved then
restored a single grid cell. The zone editor showed the live camera image.
Physical motion triggering, connection loss, and persistence after a camera
restart remain untested.
