import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:my_smart_door_bell/features/doorbell/history/models/doorbell_event.dart';
import 'package:my_smart_door_bell/features/doorbell/history/models/local_receiver_settings.dart';

class LocalReceiverClient {
  static const _storage = FlutterSecureStorage();
  static const _urlKey = 'local_receiver_url';
  static const _tokenKey = 'local_receiver_token';
  static const _cameraIdsKey = 'local_receiver_camera_ids';

  String _key(String cameraId, String field) =>
      'local_receiver_${cameraId}_$field';

  Future<LocalReceiverSettings> settings({
    String cameraId = '',
    String cameraName = '',
  }) async {
    final values = await _storage.readAll();
    return LocalReceiverSettings(
      cameraId: cameraId,
      cameraName: cameraName.isEmpty && cameraId.isNotEmpty
          ? values[_key(cameraId, 'name')] ?? ''
          : cameraName,
      url: cameraId.isEmpty
          ? values[_urlKey] ?? ''
          : values[_key(cameraId, 'url')] ?? values[_urlKey] ?? '',
      token: cameraId.isEmpty
          ? values[_tokenKey] ?? ''
          : values[_key(cameraId, 'token')] ?? values[_tokenKey] ?? '',
      outputDir: cameraId.isEmpty
          ? ''
          : values[_key(cameraId, 'output_dir')] ?? '',
    );
  }

  Future<List<LocalReceiverSettings>> allSettings() async {
    final values = await _storage.readAll();
    final ids = (jsonDecode(values[_cameraIdsKey] ?? '[]') as List)
        .whereType<String>();
    if (ids.isEmpty) {
      final legacy = await settings();
      return legacy.isConfigured ? [legacy] : [];
    }
    return [for (final id in ids) await settings(cameraId: id)];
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
    if (settings.cameraId.isEmpty) {
      await _storage.write(key: _urlKey, value: uri.toString());
      await _storage.write(key: _tokenKey, value: settings.token.trim());
      return;
    }
    final values = await _storage.readAll();
    final ids = (jsonDecode(values[_cameraIdsKey] ?? '[]') as List)
        .whereType<String>()
        .toSet();
    ids.add(settings.cameraId);
    await _storage.write(
      key: _key(settings.cameraId, 'url'),
      value: uri.toString(),
    );
    await _storage.write(
      key: _key(settings.cameraId, 'token'),
      value: settings.token.trim(),
    );
    await _storage.write(
      key: _key(settings.cameraId, 'name'),
      value: settings.cameraName,
    );
    await _storage.write(
      key: _key(settings.cameraId, 'output_dir'),
      value: settings.outputDir,
    );
    await _storage.write(key: _cameraIdsKey, value: jsonEncode(ids.toList()));
  }

  Future<String> directory(LocalReceiverSettings settings) async {
    final data = await _requestJson(settings, 'camera-settings');
    if (data is! List) {
      throw const FormatException('Invalid camera settings response.');
    }
    for (final item in data.whereType<Map>()) {
      if (item['cameraId'] == settings.cameraId) {
        return item['outputDir'] as String? ?? '';
      }
    }
    throw const FormatException('Camera is not registered on this receiver.');
  }

  Future<String> saveDirectory(
    LocalReceiverSettings settings,
    String path,
  ) async {
    final value = path.trim();
    if (!value.startsWith('/')) {
      throw const FormatException('Enter an absolute server path.');
    }
    final data = await _requestJson(
      settings,
      'camera-settings/${Uri.encodeComponent(settings.cameraId)}',
      method: 'PUT',
      body: jsonEncode({'outputDir': value}),
    );
    if (data is! Map) {
      throw const FormatException('Invalid camera settings response.');
    }
    return data['outputDir'] as String? ?? '';
  }

  Future<String> pair(String url, String code) async {
    final response = await _requestJson(
      LocalReceiverSettings(url: url, token: ''),
      'pair',
      method: 'POST',
      body: jsonEncode({'code': code}),
    );
    if (response is! Map || response['apiToken'] is! String) {
      throw const FormatException('Invalid pairing response.');
    }
    return response['apiToken'] as String;
  }

  Future<dynamic> _requestJson(
    LocalReceiverSettings settings,
    String path, {
    String method = 'GET',
    String? body,
  }) async {
    final base = Uri.parse(
      settings.url.endsWith('/') ? settings.url : '${settings.url}/',
    );
    final client = HttpClient();
    try {
      final request = await client.openUrl(method, base.resolve(path));
      request.headers.set('Authorization', 'Bearer ${settings.token}');
      if (body != null) {
        request.headers.contentType = ContentType.json;
        final encoded = utf8.encode(body);
        request.contentLength = encoded.length;
        request.add(encoded);
      }
      final response = await request.close().timeout(
        const Duration(seconds: 10),
      );
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          'Receiver returned HTTP ${response.statusCode}: ${await utf8.decodeStream(response)}',
        );
      }
      return jsonDecode(await utf8.decodeStream(response));
    } finally {
      client.close(force: true);
    }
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
      final route = settings.cameraId.isEmpty
          ? 'events'
          : 'events?cameraId=${Uri.encodeQueryComponent(settings.cameraId)}';
      final request = await client.getUrl(base.resolve(route));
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
          .where(
            (event) =>
                settings.cameraId.isEmpty ||
                event.cameraId == settings.cameraId,
          )
          .toList(growable: false);
    } finally {
      client.close(force: true);
    }
  }
}
