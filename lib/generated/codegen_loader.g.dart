// DO NOT EDIT. This is code generated via package:easy_localization/generate.dart

// ignore_for_file: prefer_single_quotes, avoid_renaming_method_parameters, constant_identifier_names

import 'dart:ui';

import 'package:easy_localization/easy_localization.dart' show AssetLoader;

class CodegenLoader extends AssetLoader{
  const CodegenLoader();

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) {
    return Future.value(mapLocales[locale.toString()]);
  }

  static const Map<String,dynamic> _uk_UA = {
  "app_bar": {
    "title": "Вітаємо домашньому екрані!"
  },
  "button": {
    "cancel": "Відміна"
  },
  "language": {
    "english": "Англійська",
    "ukrainian": "Українська"
  },
  "theme": {
    "change_theme": "Змінити тему"
  },
  "plural": {
    "zero": "Будь ласка, почніть натискати кнопку '+'",
    "one": "Ви натиснули кнопку один раз",
    "other": "Ви натиснули кнопку {} раз."
  },
  "fetch_posts": "Оновити пости",
  "system": "системна",
  "light": "світла",
  "dark": "темна",
  "resolution_aware_img": "Приклад використання зображення, яке враховує роздільну здатність екрану",
  "cameras": {
    "title": "Камери",
    "section": "Ваші камери · {}",
    "doorbell": "Вхідний дзвінок",
    "hall": "Зал",
    "not_connected": "Не підключено",
    "loading": "Завантаження камер…",
    "history": "Історія",
    "refresh": "Оновити",
    "settings": "Налаштування Aiwit",
    "connect": "Підключити",
    "retry": "Повторити",
    "account_needed": "Підключіть акаунт Aiwit, щоб відкрити дзвінок.",
    "load_failed": "Не вдалося завантажити камери.",
    "no_devices": "У цьому акаунті поки немає камер.",
    "hall_help": "Камера «Зал» ще не підключена. Додайте її в Aiwit і оновіть цей екран.",
    "close": "Зрозуміло",
    "battery": "Заряд {}%",
    "battery_charging": "Заряд {}% · заряджається",
    "battery_unavailable": "Заряд недоступний",
    "controls": "Керування камерою",
    "camera_settings": "Обліковий запис і вибір камери",
    "start_live": "Відкрити трансляцію",
    "stop_live": "Зупинити трансляцію",
    "working": "Зачекайте…",
    "ios_required": "Потрібен iOS P2P SDK",
    "connecting": "Підключення до камери…",
    "no_video": "Камера не передала відео для запису.",
    "back": "Назад",
    "account_email": "Електронна пошта акаунта",
    "password": "Пароль Aiwit",
    "show_password": "Показати пароль",
    "hide_password": "Приховати пароль",
    "client_id": "P2P ID телефона",
    "client_id_help": "Створюється автоматично для цього телефона",
    "camera_id_help": "Камеру буде вибрано після входу.",
    "camera": "Камера",
    "sign_in": "Увійти в Aiwit",
    "signed_in": "Виконано вхід як {}",
    "saved_video": "Збережене відео: {}",
    "ios_live_help": "Для трансляції на iOS потрібен P2P SDK виробника камери. Зараз у проєкті є лише бібліотека Android.",
    "setup_title": "Підключення камери",
    "setup_help": "Увійдіть, щоб завантажити камери вашого акаунта Aiwit. P2P ID цього телефона створюється автоматично.",
    "microphone_denied": "Дозвольте доступ до мікрофона, щоб говорити через камеру.",
    "talkback_failed": "Не вдалося ввімкнути двосторонній звук. Спробуйте перепідключитися до камери.",
    "screenshot": "Знімок екрана",
    "camera_audio": "Звук камери",
    "fullscreen": "На весь екран",
    "fullscreen_exit": "Згорнути",
    "microphone": "Мікрофон"
  }
};
static const Map<String,dynamic> _en_US = {
  "app_bar": {
    "title": "Welcome to the home page"
  },
  "button": {
    "cancel": "Cancel"
  },
  "language": {
    "english": "English",
    "ukrainian": "Ukrainian"
  },
  "theme": {
    "change_theme": "Change theme"
  },
  "plural": {
    "zero": "Please start pushing the 'plus' button.",
    "one": "You have pushed the button one time.",
    "other": "You have pushed the button {} times."
  },
  "fetch_posts": "Fetch posts",
  "system": "system",
  "light": "light",
  "dark": "dark",
  "resolution_aware_img": "Example of resolution-aware image usage",
  "cameras": {
    "title": "Cameras",
    "section": "Your cameras · {}",
    "doorbell": "Front doorbell",
    "hall": "Living room",
    "not_connected": "Not connected",
    "loading": "Loading cameras…",
    "history": "History",
    "refresh": "Refresh",
    "settings": "Aiwit settings",
    "connect": "Connect",
    "retry": "Retry",
    "account_needed": "Connect your Aiwit account to open the doorbell.",
    "load_failed": "Could not load cameras.",
    "no_devices": "This account has no cameras yet.",
    "hall_help": "The living room camera is not connected yet. Add it in Aiwit and refresh this screen.",
    "close": "Got it",
    "battery": "Battery {}%",
    "battery_charging": "Battery {}% · charging",
    "battery_unavailable": "Battery unavailable",
    "controls": "Camera controls",
    "camera_settings": "Account and camera selection",
    "start_live": "Open live view",
    "stop_live": "Stop live view",
    "working": "Please wait…",
    "ios_required": "iOS P2P SDK required",
    "connecting": "Connecting to camera…",
    "no_video": "The camera did not send video for this recording.",
    "back": "Back",
    "account_email": "Account email",
    "password": "Aiwit password",
    "show_password": "Show password",
    "hide_password": "Hide password",
    "client_id": "P2P client ID",
    "client_id_help": "Generated automatically for this phone",
    "camera_id_help": "A camera will be selected after sign-in.",
    "camera": "Camera",
    "sign_in": "Sign in to Aiwit",
    "signed_in": "Signed in as {}",
    "saved_video": "Saved video: {}",
    "ios_live_help": "Live capture on iOS requires the camera vendor's P2P SDK. This project currently includes the Android library.",
    "setup_title": "Connect your camera",
    "setup_help": "Sign in to load the cameras linked to your Aiwit account. This phone's P2P ID is created automatically.",
    "microphone_denied": "Allow microphone access to talk through the camera.",
    "talkback_failed": "Could not start two-way audio. Try reconnecting to the camera.",
    "screenshot": "Screenshot",
    "camera_audio": "Camera audio",
    "fullscreen": "Fullscreen",
    "fullscreen_exit": "Exit fullscreen",
    "microphone": "Microphone"
  }
};
static const Map<String, Map<String,dynamic>> mapLocales = {"uk_UA": _uk_UA, "en_US": _en_US};
}
