import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/models/aiwit_battery.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/models/aiwit_device.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/models/aiwit_session.dart';
import 'package:my_smart_door_bell/features/doorbell/recording/models/p2p_config.dart';

/// Minimal authenticated entry point for the official Aiwit/Eken API.
/// The returned session remains in memory only.
class AiwitApi {
  static const _baseUrl = 'https://api.v2.gdxp.com';
  static const _loginPath = '$_baseUrl/app_group/login';
  static const _signSuffix = 'EKDB_ni&Hb&Zt&zz^7qn9';

  Future<AiwitSession> signIn({
    required String email,
    required String password,
    required String clientId,
  }) async {
    final account = email.trim();
    final reply = await _postForm(_loginPath, {
      'username': account,
      'password': password,
      'pushToken': 'pushToken',
      'sign': md5
          .convert(utf8.encode('$account/$password$_signSuffix'))
          .toString(),
      'appSn': clientId.trim(),
    }, clientId: clientId.trim());
    final response = reply.body;
    if (response['resultCode'] != 0 || response['content'] is! Map) {
      final serverCode = response['resultCode'] ?? 'missing';
      final message = response['msg'] ?? 'No server message';
      debugPrint(
        'Aiwit sign-in rejected: HTTP ${reply.statusCode}, code $serverCode',
      );
      throw StateError(
        'Aiwit sign-in failed (HTTP ${reply.statusCode}, code $serverCode): $message',
      );
    }
    final content = Map<String, dynamic>.from(response['content'] as Map);
    final sessionId = content['session_id'];
    if (sessionId is! String || sessionId.isEmpty) {
      throw StateError('Aiwit did not return a session ID.');
    }
    return AiwitSession(
      id: sessionId,
      username: content['username'] as String? ?? account,
      clientId: clientId.trim(),
      p2pConfig: _readP2pConfig(content),
    );
  }

  /// Loads the devices bound to the signed-in Aiwit account. The official
  /// client exposes the P2P camera identifier as `device_sn`.
  Future<List<AiwitDevice>> devices(AiwitSession session) async {
    final list = await deviceRecords(session);
    return list
        .map((device) {
          final cameraId = device['device_sn']?.toString().trim() ?? '';
          final name = device['alias']?.toString().trim().isNotEmpty == true
              ? device['alias'].toString().trim()
              : device['name']?.toString().trim().isNotEmpty == true
              ? device['name'].toString().trim()
              : cameraId;
          return AiwitDevice(
            cameraId: cameraId,
            name: name,
            battery: AiwitBattery.fromRaw(device['battery_level']),
            signalDbm: _readInt(device, const [
              'rssi',
              'wifi_rssi',
              'signal',
              'signal_dbm',
            ]),
            oem: device['oem']?.toString(),
          );
        })
        .where((device) => device.cameraId.isNotEmpty)
        .toList(growable: false);
  }

  Future<List<Map<String, dynamic>>> deviceRecords(AiwitSession session) async {
    final reply = await _get(
      '$_baseUrl/app_group/list_v2/${Uri.encodeComponent(session.id)}/${Uri.encodeComponent(session.clientId)}',
      clientId: session.clientId,
    );
    final response = reply.body;
    if (response['resultCode'] != 0 || response['content'] is! Map) {
      throw StateError(
        'Aiwit device list failed (HTTP ${reply.statusCode}, '
        'code ${response['resultCode'] ?? 'missing'}): '
        '${response['msg'] ?? 'No server message'}',
      );
    }
    final content = Map<String, dynamic>.from(response['content'] as Map);
    final list = content['list'];
    if (list is! List) {
      return const [];
    }
    return list
        .whereType<Map>()
        .map(Map<String, dynamic>.from)
        .toList(growable: false);
  }

  Future<Map<String, dynamic>> deviceProperty(
    AiwitSession session,
    String cameraId,
  ) async {
    final reply = await _get(
      '$_baseUrl/device_property/${Uri.encodeComponent(cameraId)}',
      clientId: session.clientId,
    );
    return _checkedContent(reply, 'device property');
  }

  Future<Map<String, dynamic>> detectionArea(
    AiwitSession session,
    String cameraId,
  ) async {
    final reply = await _get(
      '$_baseUrl/get_detection_area/${Uri.encodeComponent(session.id)}/${Uri.encodeComponent(cameraId)}',
      clientId: session.clientId,
    );
    return _checkedContent(reply, 'detection area');
  }

  Future<void> saveDetectionArea(
    AiwitSession session,
    String cameraId,
    Map<String, Object> range,
  ) async {
    final reply = await _postForm('$_baseUrl/detection_area', {
      'session_id': session.id,
      'device_sn': cameraId,
      'monitor_range': jsonEncode(range),
    }, clientId: session.clientId);
    _checkReply(reply, 'save detection area');
  }

  Future<void> updateProperty(
    AiwitSession session,
    String cameraId,
    Map<String, String> values,
  ) async {
    final reply = await _postForm('$_baseUrl/app_update_property', {
      'session_id': session.id,
      'device_sn': cameraId,
      ...values,
    }, clientId: session.clientId);
    _checkReply(reply, 'update property');
  }

  Future<void> setNotification(
    AiwitSession session,
    String cameraId,
    int flags,
  ) async {
    final reply = await _get(
      '$_baseUrl/set_notification_v2/${Uri.encodeComponent(session.id)}/${Uri.encodeComponent(cameraId)}/$flags',
      clientId: session.clientId,
    );
    _checkReply(reply, 'set notification');
  }

  Future<List<Map<String, dynamic>>> shareRecord(
    AiwitSession session,
    String cameraId,
  ) async {
    final reply = await _get(
      '$_baseUrl/app_group/share_record/${Uri.encodeComponent(session.id)}/${Uri.encodeComponent(cameraId)}',
      clientId: session.clientId,
    );
    _checkReply(reply, 'share record');
    final records = reply.body['content'];
    if (records is! List) {
      throw StateError('Aiwit share record returned no list.');
    }
    return records.whereType<Map>().map(Map<String, dynamic>.from).toList();
  }

  void _checkReply(_AiwitReply reply, String operation) {
    if (reply.statusCode < 200 ||
        reply.statusCode >= 300 ||
        reply.body['resultCode'] != 0) {
      throw StateError(
        'Aiwit $operation failed (HTTP ${reply.statusCode}, '
        'code ${reply.body['resultCode'] ?? 'missing'}): '
        '${reply.body['msg'] ?? 'No server message'}',
      );
    }
  }

  Map<String, dynamic> _checkedContent(_AiwitReply reply, String operation) {
    _checkReply(reply, operation);
    final content = reply.body['content'];
    if (content is! Map) {
      throw StateError('Aiwit $operation returned no content.');
    }
    return Map<String, dynamic>.from(content);
  }

  Future<_AiwitReply> _postForm(
    String url,
    Map<String, String> values, {
    required String clientId,
  }) async {
    final client = HttpClient();
    try {
      final request = await client.postUrl(Uri.parse(url));
      _addOfficialHeaders(request, clientId);
      request.headers.contentType = ContentType(
        'application',
        'x-www-form-urlencoded',
      );
      request.write(
        values.entries
            .map(
              (entry) =>
                  '${Uri.encodeQueryComponent(entry.key)}=${Uri.encodeQueryComponent(entry.value)}',
            )
            .join('&'),
      );
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      final body = await utf8.decodeStream(response);
      final decoded = jsonDecode(body);
      if (decoded is! Map) {
        throw StateError('Unexpected Aiwit response.');
      }
      return _AiwitReply(
        response.statusCode,
        Map<String, dynamic>.from(decoded),
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<_AiwitReply> _get(String url, {required String clientId}) async {
    final client = HttpClient();
    try {
      final request = await client.getUrl(Uri.parse(url));
      _addOfficialHeaders(request, clientId);
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      final body = await utf8.decodeStream(response);
      final decoded = jsonDecode(body);
      if (decoded is! Map) {
        throw StateError('Unexpected Aiwit response.');
      }
      return _AiwitReply(
        response.statusCode,
        Map<String, dynamic>.from(decoded),
      );
    } finally {
      client.close(force: true);
    }
  }

  void _addOfficialHeaders(HttpClientRequest request, String clientId) {
    // These are sent by the official Aiwit Android client for both login and
    // authenticated device-list requests.
    request.headers
      ..set('AppName', 'LiveHome')
      ..set('AppLang', 'en')
      ..set('AppVersion', '2.6.2')
      ..set('SystemVersion', 'MySmartDoorBell_iOS')
      ..set('AppID', clientId)
      ..set('OS', '2');
  }

  P2pConfig _readP2pConfig(Map<String, dynamic> content) {
    const fallback = P2pConfig.defaults();
    final encryptedServers = _readServerList(content['p2p_encrypt_servers']);
    final plainServers = _readServerList(content['p2p_servers']);
    final useEncryptedP2p = encryptedServers.isNotEmpty;
    final p2pServers = useEncryptedP2p ? encryptedServers : plainServers;
    final stunServers = _readServerList(content['stun_servers']);
    final p2p = p2pServers.isNotEmpty ? p2pServers.first : null;
    final stun = stunServers.isNotEmpty ? stunServers.first : null;
    // The account API can still return the retired 9003 rendezvous endpoint.
    // The installed Aiwit Android client currently uses the 17051 endpoint.
    final retiredP2p = p2p?.host == '47.107.28.145' && p2p?.port == 9003;
    final config = P2pConfig(
      p2pServer: retiredP2p ? fallback.p2pServer : p2p?.host ?? fallback.p2pServer,
      p2pPort: retiredP2p ? fallback.p2pPort : p2p?.port ?? fallback.p2pPort,
      stunServer: retiredP2p ? fallback.stunServer : stun?.host ?? fallback.stunServer,
      stunPort: retiredP2p ? fallback.stunPort : stun?.port ?? fallback.stunPort,
      encrypt: useEncryptedP2p,
      useKcp: content['use_kcp']?.toString() == '1',
    );
    debugPrint(
      'Aiwit P2P config: '
      '${config.p2pServer}:${config.p2pPort}, '
      'STUN ${config.stunServer}:${config.stunPort}, '
      'encrypt=${config.encrypt}, '
      'useKcp=${config.useKcp}',
    );
    return config;
  }

  List<_ServerEndpoint> _readServerList(Object? value) {
    if (value is! List) {
      return const [];
    }
    return value
        .whereType<Map>()
        .map(Map<String, dynamic>.from)
        .map((server) {
          final host = server['ip']?.toString().trim() ?? '';
          final port = int.tryParse(server['port']?.toString() ?? '');
          if (host.isEmpty || port == null || port <= 0) {
            return null;
          }
          return _ServerEndpoint(host, port);
        })
        .whereType<_ServerEndpoint>()
        .toList(growable: false);
  }

  int? _readInt(Map<String, dynamic> source, List<String> keys) {
    for (final key in keys) {
      final value = source[key];
      if (value is int) {
        return value;
      }
      if (value is num) {
        return value.round();
      }
      if (value is String) {
        final parsed = int.tryParse(value.trim());
        if (parsed != null) {
          return parsed;
        }
      }
    }
    return null;
  }
}

class _ServerEndpoint {
  const _ServerEndpoint(this.host, this.port);

  final String host;
  final int port;
}

class _AiwitReply {
  const _AiwitReply(this.statusCode, this.body);

  final int statusCode;
  final Map<String, dynamic> body;
}
