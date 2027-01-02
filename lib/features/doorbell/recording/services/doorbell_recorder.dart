import 'dart:io';

import 'package:my_smart_door_bell/features/doorbell/history/models/doorbell_event.dart';
import 'package:my_smart_door_bell/features/doorbell/recording/models/p2p_config.dart';
import 'package:my_smart_door_bell/features/doorbell/recording/services/camtro_command_client.dart';
import 'package:path_provider/path_provider.dart';

/// Owns one live camera session. Android muxes its decoded video packets to MP4.
class DoorbellRecorder {
  DoorbellRecorder({CamtroCommandClient? commands})
    : _commands = commands ?? CamtroCommandClient();

  final CamtroCommandClient _commands;
  File? _recordingFile;
  String? _cameraId;
  String? _account;
  String? _clientId;
  String? _previewKey;
  String? _relayHost;
  int? _videoPort;
  int? _audioPort;
  int? _speakPort;
  var _useKcp = false;
  P2pConfig _p2pConfig = const P2pConfig.defaults();
  var _recording = false;
  var _talking = false;

  bool get isRecording => _recording;
  bool get isTalking => _talking;
  String? get previewKey => _previewKey;
  String? get relayHost => _relayHost;
  int? get videoPort => _videoPort;
  int? get audioPort => _audioPort;
  int? get speakPort => _speakPort;
  bool get useKcp => _useKcp;
  P2pConfig get p2pConfig => _p2pConfig;
  String? get cameraId => _cameraId;
  String? get clientId => _clientId;
  String? get recordingPath => _recordingFile?.path;

  /// Device-initiated pushes forwarded from the command socket
  /// (doorbell rings and motion/PIR detections).
  Stream<DoorbellEvent> get deviceEvents => _commands.deviceEvents;

  Future<File> start({
    required String account,
    required String clientId,
    required String cameraId,
    P2pConfig p2pConfig = const P2pConfig.defaults(),
  }) async {
    if (isRecording) {
      throw StateError('A P2P capture is already active.');
    }
    if ([account, clientId, cameraId].any((value) => value.trim().isEmpty)) {
      throw ArgumentError('Account, client ID, and camera ID are required.');
    }

    _account = account.trim();
    _clientId = clientId.trim();
    _cameraId = cameraId.trim();
    _useKcp = p2pConfig.useKcp;
    _p2pConfig = p2pConfig;

    try {
      final preview = await _commands.send(
        account: _account!,
        clientId: _clientId!,
        cameraId: _cameraId!,
        command: 'wakeup',
      );
      _previewKey = _extractPreviewKey(preview, source: 'wakeup');
      _setRelayEndpoint(preview);
      await _commands.send(
        account: _account!,
        clientId: _clientId!,
        cameraId: _cameraId!,
        command: 'preview-start',
      );

      final directory = await getExternalStorageDirectory();
      if (directory == null) {
        throw StateError('Recording storage is unavailable.');
      }
      final captures = Directory('${directory.path}/recordings');
      await captures.create(recursive: true);
      final file = File(
        '${captures.path}/doorbell_${DateTime.now().millisecondsSinceEpoch}.mp4',
      );
      _recordingFile = file;
      _recording = true;

      return file;
    } catch (_) {
      await stop(sendFinish: false);
      rethrow;
    }
  }

  Future<void> retryWakeup() async {
    final account = _account;
    final clientId = _clientId;
    final cameraId = _cameraId;
    if (!_recording || account == null || clientId == null || cameraId == null) {
      return;
    }
    final preview = await _commands.send(
      account: account,
      clientId: clientId,
      cameraId: cameraId,
      command: 'wakeup',
    );
    _previewKey = _extractPreviewKey(preview, source: 'wakeup');
    _setRelayEndpoint(preview);
  }

  Future<void> stop({bool sendFinish = true}) async {
    if (_talking) {
      try {
        await stopTalk();
      } on Object {
        // Closing the preview must still complete if talkback was interrupted.
      }
    }
    final cameraId = _cameraId;
    final account = _account;
    final clientId = _clientId;
    _recording = false;
    _clearSession();
    if (sendFinish && cameraId != null && account != null && clientId != null) {
      try {
        await _commands.send(
          account: account,
          clientId: clientId,
          cameraId: cameraId,
          command: 'preview-finish',
        );
      } finally {
        await _commands.close();
      }
    } else {
      await _commands.close();
    }
  }

  Future<void> startTalk() async {
    if (_talking) {
      return;
    }
    final account = _account;
    final clientId = _clientId;
    final cameraId = _cameraId;
    if (!_recording ||
        account == null ||
        clientId == null ||
        cameraId == null) {
      throw StateError('Camera preview is not connected.');
    }
    await _commands.send(
      account: account,
      clientId: clientId,
      cameraId: cameraId,
      command: 'speak-start',
    );
    _talking = true;
  }

  Future<void> stopTalk() async {
    if (!_talking) {
      return;
    }
    _talking = false;
    final account = _account;
    final clientId = _clientId;
    final cameraId = _cameraId;
    if (account == null || clientId == null || cameraId == null) {
      return;
    }
    await _commands.send(
      account: account,
      clientId: clientId,
      cameraId: cameraId,
      command: 'speak-finish',
    );
  }

  String _extractPreviewKey(
    Map<String, dynamic> response, {
    required String source,
  }) {
    final key = _tryExtractPreviewKey(response);
    if (key == null) {
      throw StateError(
        'The camera did not return a valid $source preview key.',
      );
    }
    return key;
  }

  String? _tryExtractPreviewKey(Map<String, dynamic> response) {
    final key = response['pk'];
    if (key is String && key.length == 16) {
      return key;
    }
    return null;
  }

  void _setRelayEndpoint(Map<String, dynamic> response) {
    final host = response['ip'];
    final videoPort = response['video_port'];
    final audioPort = response['audio_port'];
    final speakPort = response['speak_port'];
    if (host is String &&
        host.trim().isNotEmpty &&
        videoPort is int &&
        videoPort > 0) {
      _relayHost = host.trim();
      _videoPort = videoPort;
      if (audioPort is int && audioPort > 0) {
        _audioPort = audioPort;
      }
      if (speakPort is int && speakPort > 0) {
        _speakPort = speakPort;
      }
    }
  }

  void _clearSession() {
    _talking = false;
    _cameraId = null;
    _account = null;
    _clientId = null;
    _previewKey = null;
    _relayHost = null;
    _videoPort = null;
    _audioPort = null;
    _speakPort = null;
    _useKcp = false;
  }
}
