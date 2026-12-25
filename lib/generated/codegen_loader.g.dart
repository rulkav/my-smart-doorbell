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
  "resolution_aware_img": "Приклад використання зображення, яке враховує роздільну здатність екрану"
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
  "resolution_aware_img": "Example of resolution-aware image usage"
};
static const Map<String, Map<String,dynamic>> mapLocales = {"uk_UA": _uk_UA, "en_US": _en_US};
}
