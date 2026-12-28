import 'dart:convert';

import 'package:flutter/services.dart';

class ReceiverDefaults {
  const ReceiverDefaults({
    required this.url,
    required this.recordingsRoot,
    required this.folders,
  });

  final String url;
  final String recordingsRoot;
  final Map<String, String> folders;

  String directoryFor(String folder) =>
      '$recordingsRoot/${folders[folder] ?? folder}';

  static Future<ReceiverDefaults> load() async {
    final data = jsonDecode(
      await rootBundle.loadString('assets/config/local_receiver.json'),
    ) as Map<String, dynamic>;
    return ReceiverDefaults(
      url: data['url'] as String,
      recordingsRoot: data['recordingsRoot'] as String,
      folders: Map<String, String>.from(data['folders'] as Map),
    );
  }
}
