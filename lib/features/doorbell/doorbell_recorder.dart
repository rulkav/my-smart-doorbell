import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import 'camtro_command_client.dart';
import 'doorbell_event.dart';
import 'native_p2p_client.dart';
import 'p2p_config.dart';

/// Owns one direct VCTP2P capture. The saved file is an encrypted packet
/// capture; decoding it into a playable MP4 is the next pipeline stage.
class DoorbellRecorder {
  DoorbellRecorder({CamtroCommandClient? commands, NativeP2pClient? p2p})
    : _commands = commands ?? CamtroCommandClient(),
      _p2p = p2p ?? NativeP2pClient();

  final CamtroCommandClient _commands;
  final NativeP2pClient _p2p;
  StreamSubscription<Uint8List>? _packetSubscription;
  RandomAccessFile? _output;
  String? _cameraId;
  String? _account;
  String? _clientId;
  String? _previewKey;
  String? _relayHost;
  int? _videoPort;
  int? _audioPort;
  int? _speakPort;
  var _useKcp = false;
  var _recording = false;

  bool get isRecording => _recording;
  String? get previewKey => _previewKey;
  String? get relayHost => _relayHost;
  int? get videoPort => _videoPort;
  int? get audioPort => _audioPort;
  int? get speakPort => _speakPort;
  bool get useKcp => _useKcp;
  String? get cameraId => _cameraId;
  String? get clientId => _clientId;
  Stream<Uint8List> get packets => _p2p.packets;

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

    try {
      final preview = await _commands.send(
        account: _account!,
        clientId: _clientId!,
        cameraId: _cameraId!,
        command: 'wakeup',
        extras: const {'flag': 1},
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
        '${captures.path}/doorbell_${DateTime.now().millisecondsSinceEpoch}.vctp',
      );
      _output = await file.open(mode: FileMode.writeOnly);
      _recording = true;
      _packetSubscription = _p2p.packets.listen(_writePacket);

      return file;
    } catch (_) {
      await stop(sendFinish: false);
      rethrow;
    }
  }

  Future<void> stop({bool sendFinish = true}) async {
    final cameraId = _cameraId;
    final account = _account;
    final clientId = _clientId;
    await _packetSubscription?.cancel();
    _packetSubscription = null;
    _recording = false;
    await _p2p.stop();
    final output = _output;
    _output = null;
    if (output != null) {
      await output.close();
    }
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

  void _writePacket(Uint8List packet) {
    final output = _output;
    if (output == null) {
      return;
    }
    final header = ByteData(8)
      ..setUint32(0, 1, Endian.big)
      ..setUint32(4, packet.length, Endian.big);
    output.writeFromSync(header.buffer.asUint8List());
    output.writeFromSync(packet);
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
