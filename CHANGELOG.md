# Changelog

## Unreleased

- Kept inbound camera audio active while microphone talkback runs, with independent speaker and microphone controls. The speaker button now uses the actual playback state for its color and icon.
- Added communication audio mode and available Android echo cancellation, noise suppression, and gain control during talkback, with resource cleanup on stop.
- Kept the recording settings Save button inside the system safe area while preserving scrolling and keyboard resize.
- Added per-camera phone registration and physical ring dispatch to the always-on receiver using FCM HTTP v1. The app now requests notification permission, presents ring alerts, and routes taps to an accessible camera without enabling the microphone.
- Added receiver tests for registration and delivery logic. Deployment still requires Firebase configuration and physical device checks described in [TEST_REPORT.md](TEST_REPORT.md).
