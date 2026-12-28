class LocalReceiverSettings {
  const LocalReceiverSettings({
    required this.url,
    required this.token,
    this.cameraId = '',
    this.cameraName = '',
    this.outputDir = '',
  });

  final String url;
  final String token;
  final String cameraId;
  final String cameraName;
  final String outputDir;

  bool get isConfigured => url.isNotEmpty && token.isNotEmpty;
}
