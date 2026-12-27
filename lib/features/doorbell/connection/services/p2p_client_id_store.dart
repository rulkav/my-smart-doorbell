import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class P2pClientIdStore {
  static const _clientIdKey = 'doorbell_p2p_client_id';
  static const _cameraIdKey = 'doorbell_camera_id';
  static const _accountKey = 'doorbell_account_email';
  static const _passwordKey = 'doorbell_account_password';
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );

  Future<String> readOrCreate() async {
    final saved = await _storage.read(key: _clientIdKey);
    if (saved != null && saved.isNotEmpty) {
      return saved;
    }
    final id = 'APK_${_uuidV4()}';
    await _storage.write(key: _clientIdKey, value: id);
    return id;
  }

  Future<void> writeCameraId(String cameraId) =>
      _storage.write(key: _cameraIdKey, value: cameraId.trim());

  Future<String?> readCameraId() => _storage.read(key: _cameraIdKey);

  Future<({String email, String password})> readCredentials() async {
    final values = await _storage.readAll(
      iOptions: const IOSOptions(
        accessibility: KeychainAccessibility.first_unlock,
      ),
    );
    return (
      email: values[_accountKey] ?? '',
      password: values[_passwordKey] ?? '',
    );
  }

  Future<void> writeCredentials({
    required String email,
    required String password,
  }) async {
    await Future.wait([
      _storage.write(key: _accountKey, value: email.trim()),
      _storage.write(key: _passwordKey, value: password),
    ]);
  }

  String _uuidV4() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((value) => value.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}
