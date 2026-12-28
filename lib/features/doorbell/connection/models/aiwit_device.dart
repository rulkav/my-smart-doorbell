import 'package:my_smart_door_bell/features/doorbell/connection/models/aiwit_battery.dart';

class AiwitDevice {
  const AiwitDevice({
    required this.cameraId,
    required this.name,
    this.battery,
    this.signalDbm,
    this.oem,
  });

  final String cameraId;
  final String name;
  final AiwitBattery? battery;
  final int? signalDbm;
  final String? oem;
}
