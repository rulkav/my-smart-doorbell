import 'package:flutter_test/flutter_test.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/models/aiwit_device.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/models/aiwit_session.dart';
import 'package:my_smart_door_bell/features/doorbell/home/models/camera_catalog.dart';
import 'package:my_smart_door_bell/features/doorbell/recording/models/p2p_config.dart';

void main() {
  const session = AiwitSession(
    id: 'session',
    username: 'account',
    clientId: 'client',
    p2pConfig: P2pConfig.defaults(),
  );

  test('one connected doorbell leaves the hall card unconnected', () {
    final catalog = CameraCatalog.fromDevices(
      session: session,
      devices: const [AiwitDevice(cameraId: 'door', name: 'Front door')],
      savedCameraId: 'door',
    );

    expect(catalog.doorbell?.cameraId, 'door');
    expect(catalog.hall, isNull);
  });

  test('a saved hall camera cannot replace the doorbell card', () {
    final catalog = CameraCatalog.fromDevices(
      session: session,
      devices: const [
        AiwitDevice(cameraId: 'hall', name: 'Зал'),
        AiwitDevice(cameraId: 'door', name: 'Вхідні двері'),
      ],
      savedCameraId: 'hall',
    );

    expect(catalog.doorbell?.cameraId, 'door');
    expect(catalog.hall?.cameraId, 'hall');
  });
}
