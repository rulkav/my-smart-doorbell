class AiwitDevice {
  const AiwitDevice({
    required this.cameraId,
    required this.name,
    this.batteryPercent,
    this.signalDbm,
  });

  final String cameraId;
  final String name;
  final int? batteryPercent;
  final int? signalDbm;
}
