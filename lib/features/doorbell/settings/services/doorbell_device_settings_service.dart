import 'package:my_smart_door_bell/features/doorbell/connection/models/aiwit_session.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/services/aiwit_api.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/services/p2p_client_id_store.dart';
import 'package:my_smart_door_bell/features/doorbell/recording/services/camtro_command_client.dart';
import 'package:my_smart_door_bell/features/doorbell/settings/models/detection_zone.dart';

class DoorbellDeviceSettings {
  const DoorbellDeviceSettings({
    required this.device,
    required this.properties,
  });

  final Map<String, dynamic> device;
  final Map<String, dynamic> properties;

  int? number(String key) {
    final value = properties[key] ?? device[key];
    return value is num ? value.toInt() : int.tryParse(value?.toString() ?? '');
  }

  String? label(String key) => (properties[key] ?? device[key])?.toString();

  bool has(String key) =>
      properties.containsKey(key) || device.containsKey(key);

  int? get noticeType => number('notice_type');
  int? get pir => number('PIR');
  bool get supportsGridPir => pir == 0 || pir == 2 || pir == 130;
  bool? get motionDetection => pir == null ? null : (pir! & 2) != 0;
  bool? get humanDetection => pir == null ? null : (pir! & 128) != 0;
  bool? get motionAlert => noticeType == null ? null : (noticeType! & 2) != 0;
  bool? get ringAlert => noticeType == null ? null : (noticeType! & 1) != 0;
}

/// Reads the camera before showing controls and verifies every write by reading
/// it back. No settings are persisted in local UI state.
class DoorbellDeviceSettingsService {
  DoorbellDeviceSettingsService({
    AiwitApi? api,
    CamtroCommandClient? commands,
    P2pClientIdStore? connectionStore,
  }) : _api = api ?? AiwitApi(),
       _commands = commands ?? CamtroCommandClient(),
       _connectionStore = connectionStore ?? P2pClientIdStore();

  final AiwitApi _api;
  final CamtroCommandClient _commands;
  final P2pClientIdStore _connectionStore;

  Future<DoorbellDeviceSettings> load(
    AiwitSession session,
    String cameraId,
  ) async {
    final records = await _api.deviceRecords(session);
    final matches = records.where((record) => record['device_sn'] == cameraId);
    if (matches.isEmpty) {
      throw StateError('Camera is no longer present in the Aiwit account.');
    }
    final response = await _api.deviceProperty(session, cameraId);
    final raw = response['properties'];
    if (raw is! Map) {
      throw StateError('Camera did not return its current properties.');
    }
    return DoorbellDeviceSettings(
      device: matches.first,
      properties: Map<String, dynamic>.from(raw),
    );
  }

  Future<DoorbellDeviceSettings> setProperty(
    AiwitSession session,
    String cameraId,
    String key,
    int value,
  ) async {
    return setProperties(session, cameraId, {key: value});
  }

  Future<DoorbellDeviceSettings> setProperties(
    AiwitSession session,
    String cameraId,
    Map<String, int> values,
  ) async {
    const allowed = {'PIR', 'motion_enable', 'nn_label', 'nn_sens'};
    if (values.isEmpty || values.keys.any((key) => !allowed.contains(key))) {
      throw ArgumentError.value(
        values,
        'values',
        'Unsupported camera property',
      );
    }
    final credentials = await _connectionStore.readCredentials();
    if (credentials.email.isEmpty) {
      throw StateError('Camera account is not connected.');
    }
    try {
      await _commands.send(
        account: credentials.email,
        clientId: session.clientId,
        cameraId: cameraId,
        command: 'save-property',
        extras: {'properties': values},
      );
      await _commands.send(
        account: credentials.email,
        clientId: session.clientId,
        cameraId: cameraId,
        command: 'set-property',
        extras: {'properties': values},
      );
      await _api.updateProperty(
        session,
        cameraId,
        values.map((key, value) => MapEntry(key, '$value')),
      );
      for (var attempt = 0; attempt < 3; attempt++) {
        final confirmed = await load(session, cameraId);
        if (values.entries.every(
          (entry) => confirmed.number(entry.key) == entry.value,
        )) {
          return confirmed;
        }
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
      throw StateError('Camera did not confirm the changed properties.');
    } finally {
      await _commands.close();
    }
  }

  Future<DoorbellDeviceSettings> setNotification(
    AiwitSession session,
    String cameraId,
    int flags,
  ) async {
    if (flags < 0 || flags > 3) {
      throw ArgumentError.value(flags, 'flags');
    }
    await _api.setNotification(session, cameraId, flags);
    for (var attempt = 0; attempt < 3; attempt++) {
      final confirmed = await load(session, cameraId);
      final actual = confirmed.noticeType == 255 ? 3 : confirmed.noticeType;
      if (actual == flags) {
        return confirmed;
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    throw StateError('Camera did not confirm notification settings.');
  }

  Future<DetectionZone> loadZone(AiwitSession session, String cameraId) async {
    final content = await _api.detectionArea(session, cameraId);
    if (!content.containsKey('monitor_range')) {
      return DetectionZone(
        enabled: false,
        cells: List<bool>.filled(DetectionZone.cellCount, false),
      );
    }
    return DetectionZone.fromRange(content['monitor_range']);
  }

  Future<DetectionZone> saveZone(
    AiwitSession session,
    String cameraId,
    DetectionZone zone,
  ) async {
    final range = zone.toRange();
    final credentials = await _connectionStore.readCredentials();
    if (credentials.email.isEmpty) {
      throw StateError('Camera account is not connected.');
    }
    await _api.saveDetectionArea(session, cameraId, range);
    try {
      await _commands.send(
        account: credentials.email,
        clientId: session.clientId,
        cameraId: cameraId,
        command: 'set-property',
        extras: {
          'properties': {'monitor_range': range},
        },
      );
    } finally {
      await _commands.close();
    }
    for (var attempt = 0; attempt < 3; attempt++) {
      final confirmed = await loadZone(session, cameraId);
      if (confirmed.toRange()['list'] == range['list'] &&
          confirmed.toRange()['enable'] == range['enable']) {
        return confirmed;
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    throw StateError('Camera did not confirm its detection zone.');
  }

  Future<List<Map<String, dynamic>>> loadSharing(
    AiwitSession session,
    String cameraId,
  ) => _api.shareRecord(session, cameraId);
}
