# Smart‑Doorbell – Remote Control for Camtro Smart Doorbell

A Flutter application that acts as a remote control for the **Camtro** smart doorbell (also compatible with the Aiwit app).  The project is built using the **BLoC** pattern for state management and includes a live‑video stream, camera controls, push notifications, and multi‑environment configuration.

---

## 🎉 Quick Start

```bash
# Clone the repository
git clone git@github.com:rulkav/my-smart-doorbell.git
cd my-smart-doorbell

# Install dependencies
flutter pub get

# Generate localization files (JSON in `assets/i18n/`)
sh ./scripts/generate_l10n.sh

# Generate other resources (Freezed, Mockito, icons, etc.)
sh ./scripts/generate_runner.sh
```

---

## 📋 Configuration

### Credentials

Place `credentials_development.json` and `credentials_production.json` in the `assets/` directory.  Do **not** commit these files to Git.  Example structure:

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

---

## 🚀 Features

| Feature | Description |
|---------|-------------|
| Live Video | View real‑time video stream from Camtro.
| Camera Controls | Zoom, tilt, light toggle, and more.
| Push Notifications | Firebase Cloud Messaging integration.
| Localization | i18n support via JSON files in `assets/i18n/`.
| Testing | Unit tests included with `flutter_test`.
| BLoC State Management | Clean architecture with feature‑based BLoC.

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
