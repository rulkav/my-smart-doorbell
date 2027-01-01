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
  static const _discoveryPort = 8766;

  Future<LocalReceiverSettings> autoSetup({
    required String cameraId,
    required String cameraName,
    required String fallbackUrl,
  }) async {
    final candidates = <String>[];
    final discovered = await _discoverReceiver();
    if (discovered != null) {
      candidates.add(discovered);
    }
    if (!candidates.contains(fallbackUrl)) {
      candidates.add(fallbackUrl);
    }
    Object? lastError;
    for (final url in candidates) {
      try {
        final data = await _requestJson(
          LocalReceiverSettings(url: url, token: ''),
          'auto-setup',
        );
        if (data is! Map ||
            data['apiToken'] is! String ||
            data['cameras'] is! List) {
          throw const FormatException('Invalid receiver setup response.');
        }
        final cameras = data['cameras'] as List;
        final matches = cameras.whereType<Map>().where(
          (camera) => camera['cameraId'] == cameraId,
        );
        if (matches.isEmpty) {
          throw const FormatException(
            'This camera is not registered on the receiver.',
          );
        }
        final settings = LocalReceiverSettings(
          cameraId: cameraId,
          cameraName: cameraName,
          url: url,
          token: data['apiToken'] as String,
          outputDir: matches.first['outputDir'] as String? ?? '',
        );
        await save(settings);
        return settings;
      } catch (error) {
        lastError = error;
      }
    }
    throw lastError ?? const FormatException('No Home Cameras receiver found.');
  }

  Future<String?> _discoverReceiver() async {
    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;
      final responseReady = socket
          .firstWhere((event) => event == RawSocketEvent.read)
          .timeout(const Duration(seconds: 2));
      socket.send(
        utf8.encode('DOORBELL_DISCOVER_V1'),
        InternetAddress('255.255.255.255'),
        _discoveryPort,
      );
      await responseReady;
      final packet = socket.receive();
      if (packet == null) {
        return null;
      }
      final response = jsonDecode(utf8.decode(packet.data));
      if (response is! Map ||
          response['service'] != 'home-cameras' ||
          response['port'] is! int) {
        return null;
      }
      return 'http://${packet.address.address}:${response['port']}';
    } catch (_) {
      return null;
    } finally {
      socket?.close();
    }
  }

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

  Future<({int days, bool recordAudio})> historySettings(
    LocalReceiverSettings settings,
  ) async {
    final data = await _requestJson(
      settings,
      'history-settings/${Uri.encodeComponent(settings.cameraId)}',
    );
    if (data is! Map || data['days'] is! int || data['recordAudio'] is! bool) {
      throw const FormatException('Invalid history settings response.');
    }
    final result = (
      days: data['days'] as int,
      recordAudio: data['recordAudio'] as bool,
    );
    await _storage.write(
      key: _key(settings.cameraId, 'history_days'),
      value: '${result.days}',
    );
    await _storage.write(
      key: _key(settings.cameraId, 'record_audio'),
      value: '${result.recordAudio}',
    );
    return result;
  }

  Future<({int days, bool recordAudio})> cachedHistorySettings(
    String cameraId,
  ) async {
    final values = await _storage.readAll();
    final days =
        int.tryParse(values[_key(cameraId, 'history_days')] ?? '') ?? 30;
    return (
      days: days.clamp(1, 365),
      recordAudio: values[_key(cameraId, 'record_audio')] != 'false',
    );
  }

  Future<({int days, bool recordAudio})> saveHistorySettings(
    LocalReceiverSettings settings, {
    required int days,
    required bool recordAudio,
  }) async {
    await _requestJson(
      settings,
      'history-settings/${Uri.encodeComponent(settings.cameraId)}',
      method: 'PUT',
      body: jsonEncode({'days': days, 'recordAudio': recordAudio}),
    );
    return historySettings(settings);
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

  Future<void> registerPushDevice(
    LocalReceiverSettings settings, {
    required String deviceId,
    required String fid,
    required List<String> cameraIds,
  }) async {
    await _requestJson(
      settings,
      'push-devices',
      method: 'POST',
      body: jsonEncode({
        'deviceId': deviceId,
        'fid': fid,
        'cameraIds': cameraIds,
      }),
    );
  }

  Future<void> unregisterPushDevice(
    LocalReceiverSettings settings,
    String deviceId,
  ) async {
    await _requestJson(
      settings,
      'push-devices/${Uri.encodeComponent(deviceId)}',
      method: 'DELETE',
    );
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
            final thumbnailPath = event['thumbnailPath'];
            if (thumbnailPath is String && thumbnailPath.isNotEmpty) {
              event['thumbnailPath'] = base.resolve(thumbnailPath).toString();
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
