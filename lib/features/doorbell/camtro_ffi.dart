import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

typedef _StartNative =
    Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Int32, Pointer<Utf8>, Int32);
typedef _StartDart =
    int Function(Pointer<Utf8>, Pointer<Utf8>, int, Pointer<Utf8>, int);
typedef _PeerNative = Int32 Function(Pointer<Utf8>);
typedef _PeerDart = int Function(Pointer<Utf8>);
typedef _PollNative = Int32 Function(Pointer<Uint8>, Int32);
typedef _PollDart = int Function(Pointer<Uint8>, int);
typedef _IntNative = Int32 Function();
typedef _IntDart = int Function();
typedef _StopNative = Void Function();
typedef _StopDart = void Function();

class CamtroFfi {
  CamtroFfi._(DynamicLibrary library)
    : _start = library.lookupFunction<_StartNative, _StartDart>('camtro_start'),
      _connect = library.lookupFunction<_PeerNative, _PeerDart>(
        'camtro_connect',
      ),
      _disconnect = library.lookupFunction<_PeerNative, _PeerDart>(
        'camtro_disconnect',
      ),
      _poll = library.lookupFunction<_PollNative, _PollDart>('camtro_poll'),
      _natType = library.lookupFunction<_IntNative, _IntDart>(
        'camtro_nat_type',
      ),
      _stop = library.lookupFunction<_StopNative, _StopDart>('camtro_stop');

  factory CamtroFfi.load() {
    if (!Platform.isAndroid) {
      throw UnsupportedError(
        'Camtro P2P currently supports Android arm64 only.',
      );
    }
    return CamtroFfi._(DynamicLibrary.open('libcamtro_ffi.so'));
  }

  final _StartDart _start;
  final _PeerDart _connect;
  final _PeerDart _disconnect;
  final _PollDart _poll;
  final _IntDart _natType;
  final _StopDart _stop;

  int start(String clientId) {
    final client = clientId.toNativeUtf8();
    // Aiwit/Eken's current VCTP2P rendezvous server, verified from its
    // installed Android client while connected to this doorbell.
    final p2pServer = '47.107.28.145'.toNativeUtf8();
    final stunServer = '47.91.164.241'.toNativeUtf8();
    try {
      return _start(client, p2pServer, 9003, stunServer, 17051);
    } finally {
      malloc.free(client);
      malloc.free(p2pServer);
      malloc.free(stunServer);
    }
  }

  int connect(String peerId) => _withPeer(peerId, _connect);

  int disconnect(String peerId) => _withPeer(peerId, _disconnect);

  int get natType => _natType();

  Uint8List? poll(Pointer<Uint8> buffer, int capacity) {
    final length = _poll(buffer, capacity);
    if (length == 0) {
      return null;
    }
    if (length < 0) {
      throw StateError(
        'P2P packet needs ${-length} bytes; buffer has $capacity.',
      );
    }
    return Uint8List.fromList(buffer.asTypedList(length));
  }

  void stop() => _stop();

  int _withPeer(String peerId, _PeerDart operation) {
    final peer = peerId.toNativeUtf8();
    try {
      return operation(peer);
    } finally {
      malloc.free(peer);
    }
  }
}
