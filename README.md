# Smart‑Doorbell – Remote Control for Camtro Smart Doorbell

For unattended local ring and motion recordings, see
[local_recorder/README.md](local_recorder/README.md). The computer receiver
saves MP4 files in a configurable folder and exposes them to the app's Events
screen. The receiver runs independently of the phone app.

The Flutter doorbell code is grouped by function in `lib/features/doorbell/`:
`home` (entry screen), `connection` (Aiwit account and camera setup),
`live_preview` (live video UI), `history` (events and playback), and
`recording` (P2P capture). Each function keeps its models, screens, services,
widgets, and Bloc code in the corresponding folders when needed. Public
imports go through `lib/features/features.dart`, which exports
`lib/features/doorbell/doorbell.dart`. Android's
native camera bridge remains in `android/`.

A Flutter application that acts as a remote control for the **Camtro** smart doorbell (also compatible with the Aiwit app). The project uses **BLoC** state management and includes live video, camera controls, receiver-backed ring notifications, and multiple environments. Ring notifications require the Firebase and receiver setup below.

---

## 🎉 Quick Start

```bash
# Clone the repository
git clone git@github.com:rulkav/my-smart-doorbell.git
cd my-smart-doorbell

# Install dependencies
flutter pub get

# Add your local app config files before running the app
cp assets/config_dev.example.json assets/config_dev.json
cp assets/config_production.example.json assets/config_production.json

# Generate localization files (JSON in `assets/i18n/`)
sh ./scripts/generate_l10n.sh

# Generate other resources (Freezed, Mockito, icons, etc.)
sh ./scripts/generate_runner.sh
```

---

## 📋 Configuration

### Credentials

The app reads `assets/config_dev.json` for the `dev` flavor and
`assets/config_production.json` for `prod`. Copy the included example files,
then set `apiBaseUrl` to your service's actual endpoint. These two local config
files are ignored by Git. If you already have working files on another
computer, copy them securely instead of replacing them with the examples.
The format is:

```json
{
  "appName": "SmartDoorbell",
  "apiBaseUrl": "https://api.camtro.com",
  "refreshTokenPath": "/auth/refresh",
  "refreshTokenRequestField": "refreshToken",
  "accessTokenResponseField": "accessToken",
  "refreshTokenResponseField": "refreshToken"
}
```

### Environments (Flavors)

- **dev** – Development build.
- **prod** – Production build.

```bash
# Development
flutter run --flavor dev

# Production build
flutter build apk --flavor prod
```

Keep the tracked `android/` directory when cloning or downloading this project.
It contains the native camera bridge and MP4 recorder needed by the Android app.
Flutter recreates local build files such as `android/local.properties` and the
Gradle wrapper on the new computer. The Kotlin DSL Gradle files created by
`flutter create` are not used by this project's Groovy Gradle setup.

For recording ring and motion events while the app is closed, set up the
[computer receiver](local_recorder/README.md) on the computer that will stay
on. The receiver's account, Keychain entry, API key, and recordings are local
machine data and are not part of the Git repository. Configure the receiver URL
and API key again in the phone app when moving to a different computer.

### Physical ring notifications

The always-on receiver recognizes physical `RING` events, registers phones per
camera, and sends high-priority FCM notifications. Follow the
[receiver push setup](local_recorder/README.md#ring-push-setup) before relying on
alerts. Firebase client values are supplied at build time; the server's Google
credentials stay on the receiver. The repository contains neither. A build
without Firebase values still supports video and local recording, but does not
register for ring push.

The receiver uses one household API key for its configured cameras. A phone
with that key can register for any of those cameras; the app also checks the
signed-in Aiwit camera catalog before registering and before opening a ring.
This is not a per-user authorization service. Keep the receiver and its API key
on a trusted LAN or private tunnel, and use separate receivers/keys where
households need separate access.

---

## 🚀 Features

| Feature | Description |
|---------|-------------|
| Live Video | View real‑time video stream from Camtro.
| Camera Controls | Zoom, tilt, light toggle, and more.
| Ring Notifications | Receiver-backed FCM alerts after Firebase setup; tap opens the authorized camera. |
| Localization | i18n support via JSON files in `assets/i18n/`.
| Testing | Unit tests included with `flutter_test`.
| BLoC State Management | Clean architecture with feature‑based BLoC.

---

### Doorbell playback and device settings

Recorded clips in Events have a seek bar with elapsed and total time. Drag or
tap the bar to seek; its position follows the video player during playback and
returns to the confirmed position if seeking fails.

Open **Settings → Front doorbell** for a camera menu. **Connect to device**
configures the local receiver address and pairing; **File save path** sets its
recording directory after the receiver is connected. **Doorbell Camera
Settings** opens the camera's **Info**, **More Settings**, and **Device
Sharing** tabs. This camera settings entry appears for the doorbell only.
Info reads available battery, signal, ringer volume, time zone, serial, MAC,
and firmware values. More Settings reads the camera's motion and human
detection values, motion and ring alerts, human bounding box, and detection
accuracy. The **Human Detection Zones** row opens a separate 24 × 18 grid
editor over the Android live camera view. Delete, Reverse, Eraser, and Save
edit the grid.
Controls load from Aiwit on opening and require a confirmed write and readback;
an unsuccessful change restores the last confirmed state. Device Sharing shows
the owner and the current share records. Inviting or removing people is not
available from Home Cameras yet.

The camera settings are distinct from the local receiver's connection and
recording directory. The zone editor requires Android live video and a camera
that returns Aiwit's 24 × 18 grid format.

---

## 📱 Running the App

```bash
# Run on a connected Android device
flutter run --flavor dev

# Run on an iOS simulator
flutter run --flavor dev --device-id=ios-sim-xxxx

# Run on the web
flutter run -d web-server --flavor dev
```

---

## 🤝 Contributing

1. Fork the repository.
2. Create a feature branch: `git checkout -b feature/your-feature`.
3. Commit your changes: `git commit -am "Add your changes"`.
4. Push to the branch: `git push origin feature/your-feature`.
5. Open a pull request.

---

## 📄 License

MIT © 2026 – rulka.vin@gmail.com

---

<details>
<summary>Maintainer</summary>
<a href="mailto:rulka.vin@gmail.com" alt="Maintainer">
  <img src="https://img.shields.io/static/v1?label=John%20Ethar&message=Maintainer&color=red" />
</a>
</details>
