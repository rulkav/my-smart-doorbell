import 'package:flutter_test/flutter_test.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/models/aiwit_session.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/services/aiwit_api.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/services/p2p_client_id_store.dart';
import 'package:my_smart_door_bell/features/doorbell/recording/models/p2p_config.dart';
import 'package:my_smart_door_bell/features/doorbell/recording/services/camtro_command_client.dart';
import 'package:my_smart_door_bell/features/doorbell/settings/models/detection_zone.dart';
import 'package:my_smart_door_bell/features/doorbell/settings/services/doorbell_device_settings_service.dart';

class _Api extends AiwitApi {
  final properties = <String, dynamic>{'PIR': 2, 'motion_enable': 0};
  final device = <String, dynamic>{'device_sn': 'camera', 'notice_type': 3};
  bool applyUpdates = true;
  Map<String, Object>? zoneRange;

  @override
  Future<List<Map<String, dynamic>>> deviceRecords(
    AiwitSession session,
  ) async => [device];

  @override
  Future<Map<String, dynamic>> deviceProperty(
    AiwitSession session,
    String cameraId,
  ) async => {'properties': properties};

  @override
  Future<void> updateProperty(
    AiwitSession session,
    String cameraId,
    Map<String, String> values,
  ) async {
    if (applyUpdates) {
      properties.addAll(
        values.map((key, value) => MapEntry(key, int.parse(value))),
      );
    }
  }

  @override
  Future<Map<String, dynamic>> detectionArea(
    AiwitSession session,
    String cameraId,
  ) async => zoneRange == null ? {} : {'monitor_range': zoneRange};

  @override
  Future<void> saveDetectionArea(
    AiwitSession session,
    String cameraId,
    Map<String, Object> range,
  ) async {
    if (applyUpdates) {
      zoneRange = range;
    }
  }
}

class _Commands extends CamtroCommandClient {
  final calls = <String>[];
  final payloads = <Map<String, Object?>>[];

  @override
  Future<Map<String, dynamic>> send({
    required String account,
    required String clientId,
    required String cameraId,
    required String command,
    Map<String, Object?> extras = const {},
  }) async {
    calls.add(command);
    payloads.add(extras);
    return {'err_no': 0};
  }

  @override
  Future<void> close() async {}
}

class _Credentials extends P2pClientIdStore {
  @override
  Future<({String email, String password})> readCredentials() async =>
      (email: 'owner@example.test', password: 'unused');
}

const _session = AiwitSession(
  id: 'session',
  username: 'owner@example.test',
  clientId: 'client',
  p2pConfig: P2pConfig.defaults(),
);

void main() {
  test('camera property and notification bits map to the Aiwit controls', () {
    const settings = DoorbellDeviceSettings(
      device: {'notice_type': 3, 'ring_volume': 5},
      properties: {'PIR': 130, 'nn_label': 1, 'nn_sens': 25},
    );
    expect(settings.motionDetection, isTrue);
    expect(settings.humanDetection, isTrue);
    expect(settings.motionAlert, isTrue);
    expect(settings.ringAlert, isTrue);
    expect(settings.number('nn_sens'), 25);
    expect(settings.number('ring_volume'), 5);
  });

  test('unknown settings remain unavailable instead of defaulting to off', () {
    const settings = DoorbellDeviceSettings(device: {}, properties: {});
    expect(settings.motionDetection, isNull);
    expect(settings.humanDetection, isNull);
    expect(settings.motionAlert, isNull);
    expect(settings.ringAlert, isNull);
  });

  test(
    'multi-property change uses Aiwit commands and confirms readback',
    () async {
      final api = _Api();
      final commands = _Commands();
      final service = DoorbellDeviceSettingsService(
        api: api,
        commands: commands,
        connectionStore: _Credentials(),
      );

      final confirmed = await service.setProperties(_session, 'camera', {
        'PIR': 130,
        'motion_enable': 1,
      });
      expect(commands.calls, ['save-property', 'set-property']);
      expect(commands.payloads.first['properties'], {
        'PIR': 130,
        'motion_enable': 1,
      });
      expect(confirmed.pir, 130);
      expect(confirmed.number('motion_enable'), 1);
    },
  );

  test('unconfirmed camera writes fail instead of changing UI state', () async {
    final api = _Api()..applyUpdates = false;
    final service = DoorbellDeviceSettingsService(
      api: api,
      commands: _Commands(),
      connectionStore: _Credentials(),
    );
    await expectLater(
      service.setProperty(_session, 'camera', 'PIR', 130),
      throwsStateError,
    );
    expect(api.properties['PIR'], 2);
  });

  test(
    'zone write sends the grid to API and device then checks readback',
    () async {
      final api = _Api();
      final commands = _Commands();
      final service = DoorbellDeviceSettingsService(
        api: api,
        commands: commands,
        connectionStore: _Credentials(),
      );
      final cells = List<bool>.filled(DetectionZone.cellCount, false)
        ..[0] = true;
      final zone = DetectionZone(enabled: true, cells: cells);

      final confirmed = await service.saveZone(_session, 'camera', zone);
      expect(api.zoneRange, zone.toRange());
      expect(commands.calls, ['set-property']);
      expect(commands.payloads.single['properties'], {
        'monitor_range': zone.toRange(),
      });
      expect(confirmed.cells[0], isTrue);
    },
  );
}
