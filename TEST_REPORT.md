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
