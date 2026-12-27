import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'doorbell_event.dart';

class LocalReceiverSettings {
  const LocalReceiverSettings({required this.url, required this.token});

  final String url;
  final String token;

  bool get isConfigured => url.isNotEmpty && token.isNotEmpty;
}

class LocalReceiverClient {
  static const _storage = FlutterSecureStorage();
  static const _urlKey = 'local_receiver_url';
  static const _tokenKey = 'local_receiver_token';

  Future<LocalReceiverSettings> settings() async {
    final values = await _storage.readAll();
    return LocalReceiverSettings(
      url: values[_urlKey] ?? '',
      token: values[_tokenKey] ?? '',
    );
  }

  Future<void> save(LocalReceiverSettings settings) async {
    final uri = Uri.tryParse(settings.url.trim());
    if (uri == null ||
        !uri.hasAuthority ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw const FormatException(
        'Enter a valid http:// or https:// receiver URL.',
      );
    }
    await _storage.write(key: _urlKey, value: uri.toString());
    await _storage.write(key: _tokenKey, value: settings.token.trim());
  }

  Future<List<DoorbellEvent>> events(LocalReceiverSettings settings) async {
    if (!settings.isConfigured) {
      return const [];
    }
    final base = Uri.parse(
      settings.url.endsWith('/') ? settings.url : '${settings.url}/',
    );
    final client = HttpClient();
    try {
      final request = await client.getUrl(base.resolve('events'));
      request.headers.set('Authorization', 'Bearer ${settings.token}');
      final response = await request.close().timeout(
        const Duration(seconds: 10),
      );
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('Receiver returned HTTP ${response.statusCode}');
      }
      final data = jsonDecode(await utf8.decodeStream(response));
      if (data is! List) {
        throw const FormatException('Invalid receiver response.');
      }
      return data
          .whereType<Map>()
          .map((value) {
            final event = Map<String, dynamic>.from(value);
            final videoPath = event['videoPath'];
            if (videoPath is String && videoPath.isNotEmpty) {
              event['videoPath'] = base.resolve(videoPath).toString();
            }
            return DoorbellEvent.fromMap(event);
          })
          .toList(growable: false);
    } finally {
      client.close(force: true);
    }
  }
}
