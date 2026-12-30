import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:my_smart_door_bell/features/doorbell/history/models/doorbell_event.dart';

class CamtroCommandClient {
  static const _host = '8.222.190.34';
  static const _port = 8891;
  static const _secret = 'eead%Hb27Zf\$v#vG';

  SecureSocket? _socket;
  _JsonObjectReader? _reader;
  String? _account;
  String? _clientId;
  String? _cameraId;
  Timer? _keepalive;
  final StreamController<DoorbellEvent> _deviceEvents =
      StreamController<DoorbellEvent>.broadcast();

  /// Device-initiated pushes received over the command socket
  /// (doorbell rings and motion/PIR detections).
  Stream<DoorbellEvent> get deviceEvents => _deviceEvents.stream;

  Future<Map<String, dynamic>> send({
    required String account,
    required String clientId,
    required String cameraId,
    required String command,
    Map<String, Object?> extras = const {},
  }) async {
    await _ensureConnected(account: account, clientId: clientId);
    _cameraId = cameraId;
    final socket = _socket!;
    final reader = _reader!;
    final responseFuture = reader.next(command, const Duration(seconds: 15));
    socket.add(
      utf8.encode(
        jsonEncode({
          'cmd': command,
          'udid': clientId,
          'peer': cameraId,
          ...extras,
        }),
      ),
    );
    await socket.flush();
    final response = await responseFuture;
    _logResponse(command, response);
    // Aiwit proceeds from save-property on receipt of the response even when
    // that response omits err_no. Settings also require a fresh server read
    // after set-property before the UI accepts a changed value.
    if (response['err_no'] != 0 &&
        !(command == 'save-property' && response['err_no'] == null)) {
      throw StateError('$command failed: ${response['err_no']}');
    }
    _startKeepalive();
    return response;
  }

  Future<void> _ensureConnected({
    required String account,
    required String clientId,
  }) async {
    if (_socket != null && _account == account && _clientId == clientId) {
      return;
    }
    await close();
    final socket = await SecureSocket.connect(
      _host,
      _port,
      timeout: const Duration(seconds: 8),
      onBadCertificate: (_) => true,
    );
    final reader = _JsonObjectReader(
      socket,
      onMessage: (message) => _handleServerMessage(socket, clientId, message),
    );
    try {
      socket.add(
        utf8.encode(
          jsonEncode({
            'cmd': 'login',
            'udid': clientId,
            'username': account,
            'pushToken': '',
            'lang': 'en',
            'AppName': 'LiveHome',
            'k': '0${md5.convert(utf8.encode('$_secret${clientId}login'))}',
          }),
        ),
      );
      await socket.flush();
      final login = await reader.next('login', const Duration(seconds: 8));
      _logResponse('login', login);
      if (login['err_no'] != 0) {
        throw StateError('Aiwit command login failed: ${login['err_no']}');
      }
      _socket = socket;
      _reader = reader;
      _account = account;
      _clientId = clientId;
    } catch (_) {
      await reader.close();
      await socket.close();
      rethrow;
    }
  }

  Future<void> close() async {
    final reader = _reader;
    final socket = _socket;
    _reader = null;
    _socket = null;
    _account = null;
    _clientId = null;
    _cameraId = null;
    _keepalive?.cancel();
    _keepalive = null;
    if (reader != null) {
      await reader.close();
    }
    if (socket != null) {
      await socket.close();
    }
  }

  void _startKeepalive() {
    if (_keepalive != null) {
      return;
    }
    _keepalive = Timer.periodic(const Duration(seconds: 10), (_) {
      _sendPing();
    });
  }

  void _sendPing() {
    final socket = _socket;
    final account = _account;
    final clientId = _clientId;
    final cameraId = _cameraId;
    if (socket == null ||
        account == null ||
        clientId == null ||
        cameraId == null) {
      return;
    }
    socket.add(
      utf8.encode(
        jsonEncode({
          'cmd': 'ping',
          'udid': clientId,
          'account': account,
          'peer': cameraId,
        }),
      ),
    );
    socket.flush();
  }

  void _handleServerMessage(
    SecureSocket socket,
    String clientId,
    Map<String, dynamic> message,
  ) {
    final cmd = message['cmd'];
    if (cmd == 'heartbeat') {
      if (message.containsKey('sn')) {
        socket.add(
          utf8.encode(
            jsonEncode({
              'cmd': 'heartbeat',
              'udid': clientId,
              'sn': message['sn'],
            }),
          ),
        );
        socket.flush();
      }
      return;
    }
    final type = _eventTypeForMessage(message);
    if (type == null) {
      return;
    }
    final peer = message['peer'];
    final cameraId = _cameraId ?? (peer is String ? peer : null) ?? '';
    _deviceEvents.add(
      DoorbellEvent(
        id: DoorbellEvent.newId(),
        cameraId: cameraId,
        cameraName: '',
        type: type,
        startedAt: DateTime.now(),
      ),
    );
    debugPrint('Aiwit device push: $cmd -> $type event (camera: $cameraId)');
  }

  /// Ring/PIR pushes arrive as preview-start or wakeup with wakeup_type.
  static DoorbellEventType? _eventTypeForMessage(Map<String, dynamic> message) {
    final command = message['cmd'];
    if (command == 'preview-start' || command == 'wakeup') {
      return switch (message['wakeup_type']?.toString().toUpperCase()) {
        'RING' => DoorbellEventType.ring,
        'PIR' => DoorbellEventType.motion,
        _ => null,
      };
    }
    return switch (command) {
      'motion' || 'pir' => DoorbellEventType.motion,
      'doorbell' || 'call' || 'ring' => DoorbellEventType.ring,
      _ => null,
    };
  }

  void _logResponse(String command, Map<String, dynamic> response) {
    final pk = response['pk'];
    final summary = <String, Object?>{
      'err_no': response['err_no'],
      'peer': response['peer'],
      'ip': response['ip'],
      'area': response['area'],
      'video_port': response['video_port'],
      'audio_port': response['audio_port'],
      'speak_port': response['speak_port'],
      'pk_len': pk is String ? pk.length : null,
    }..removeWhere((_, value) => value == null);
    debugPrint('Aiwit command $command response: $summary');
  }
}

class _JsonObjectReader {
  _JsonObjectReader(Stream<List<int>> source, {this._onMessage}) {
    _subscription = utf8.decoder
        .bind(source)
        .listen(
          (chunk) {
            _buffer.write(chunk);
            _drain();
          },
          onError: (Object error, StackTrace stackTrace) {
            _pending?.completeError(error, stackTrace);
            _pending = null;
          },
        );
  }

  final _buffer = StringBuffer();
  final void Function(Map<String, dynamic>)? _onMessage;
  late final StreamSubscription<String> _subscription;
  Completer<Map<String, dynamic>>? _pending;
  String? _pendingCommand;

  Future<Map<String, dynamic>> next(String command, Duration timeout) {
    if (_pending != null) {
      throw StateError('A command response is already pending.');
    }
    _pendingCommand = command;
    final pending = Completer<Map<String, dynamic>>();
    _pending = pending;
    return pending.future.timeout(
      timeout,
      onTimeout: () {
        if (identical(_pending, pending)) {
          _pending = null;
          _pendingCommand = null;
        }
        throw TimeoutException('Timed out waiting for $command.');
      },
    );
  }

  void _drain() {
    final source = _buffer.toString();
    var start = -1;
    var depth = 0;
    var quoted = false;
    var escaped = false;
    var consumed = 0;
    for (var index = 0; index < source.length; index++) {
      final character = source[index];
      if (quoted) {
        if (escaped) {
          escaped = false;
        } else if (character == '\\') {
          escaped = true;
        } else if (character == '"') {
          quoted = false;
        }
      } else if (character == '"') {
        quoted = true;
      } else if (character == '{') {
        if (depth == 0) {
          start = index;
        }
        depth++;
      } else if (character == '}' && depth > 0) {
        depth--;
        if (depth == 0 && start >= 0) {
          final value = jsonDecode(source.substring(start, index + 1));
          if (value is Map<String, dynamic>) {
            if (value['cmd'] == 'heartbeat') {
              _onMessage?.call(value);
            }
            if (value['cmd'] == _pendingCommand) {
              _pending?.complete(value);
              _pending = null;
              _pendingCommand = null;
            } else if (value['cmd'] != 'heartbeat') {
              _onMessage?.call(value);
            }
          }
          consumed = index + 1;
          start = -1;
        }
      }
    }
    if (consumed > 0) {
      _buffer
        ..clear()
        ..write(source.substring(consumed));
    }
  }

  Future<void> close() => _subscription.cancel();
}
