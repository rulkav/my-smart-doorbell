import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:my_smart_door_bell/features/doorbell/recording/models/p2p_config.dart';

class NativeP2pClient {
  NativeP2pClient() {
    _channel.setMethodCallHandler(_handleCall);
  }

  static const _channel = MethodChannel('smart_doorbell/p2p');
  final _packets = StreamController<Uint8List>.broadcast();

  Stream<Uint8List> get packets => _packets.stream;

  Future<void> start(
    String clientId, {
    P2pConfig config = const P2pConfig.defaults(),
  }) async {
    if (!Platform.isAndroid) {
      throw UnsupportedError(
        'Live P2P video is currently available on Android.',
      );
    }
    await _channel.invokeMethod<void>('start', {
      'clientId': clientId,
      'p2pServer': config.p2pServer,
      'p2pPort': config.p2pPort,
      'stunServer': config.stunServer,
      'stunPort': config.stunPort,
      'encrypt': config.encrypt,
    });
  }

  Future<void> connect(String cameraId) =>
      _channel.invokeMethod<void>('connect', {'cameraId': cameraId});

  Future<void> stop() => _channel.invokeMethod<void>('stop');

  Future<dynamic> _handleCall(MethodCall call) async {
    if (call.method != 'packet') {
      return null;
    }
    final data = call.arguments is Uint8List
        ? call.arguments as Uint8List
        : (call.arguments as Map?)?['data'];
    if (data is Uint8List && !_packets.isClosed) {
      _packets.add(data);
    }
    return null;
  }
}
