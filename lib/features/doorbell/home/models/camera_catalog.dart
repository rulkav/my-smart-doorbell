import 'package:my_smart_door_bell/features/doorbell/connection/models/aiwit_device.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/models/aiwit_session.dart';

class CameraCatalog {
  const CameraCatalog({
    required this.session,
    required this.devices,
    required this.doorbell,
    this.hall,
  });

  factory CameraCatalog.fromDevices({
    required AiwitSession session,
    required List<AiwitDevice> devices,
    String? savedCameraId,
  }) {
    AiwitDevice? doorbell;
    AiwitDevice? hall;
    for (final device in devices) {
      final name = device.name.toLowerCase();
      final isHall =
          name.contains('зал') ||
          name.contains('hall') ||
          name.contains('living');
      if (device.cameraId == savedCameraId && !isHall) {
        doorbell = device;
      }
      if (isHall) {
        hall ??= device;
      }
    }
    if (doorbell == null) {
      for (final device in devices) {
        final name = device.name.toLowerCase();
        if (name.contains('door') ||
            name.contains('дзвін') ||
            name.contains('двер')) {
          doorbell = device;
          break;
        }
      }
    }
    if (doorbell == null) {
      for (final device in devices) {
        if (device.cameraId != hall?.cameraId) {
          doorbell = device;
          break;
        }
      }
    }
    if (hall?.cameraId == doorbell?.cameraId) {
      hall = null;
    }
    return CameraCatalog(
      session: session,
      devices: devices,
      doorbell: doorbell,
      hall: hall,
    );
  }

  final AiwitSession session;
  final List<AiwitDevice> devices;
  final AiwitDevice? doorbell;
  final AiwitDevice? hall;
}

class CameraSelection {
  const CameraSelection({required this.catalog, required this.device});

  final CameraCatalog catalog;
  final AiwitDevice device;
}
