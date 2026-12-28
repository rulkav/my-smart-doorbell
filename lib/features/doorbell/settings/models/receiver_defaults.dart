import 'dart:convert';

import 'package:flutter/services.dart';

class ReceiverDefaults {
  const ReceiverDefaults({required this.url, required this.outputDir});

  final String url;
  final String outputDir;

  static Future<ReceiverDefaults> load() async {
    final data = jsonDecode(
      await rootBundle.loadString('assets/config/local_receiver.json'),
    ) as Map<String, dynamic>;
    return ReceiverDefaults(
      url: data['url'] as String,
      outputDir: data['outputDir'] as String,
    );
  }
}
