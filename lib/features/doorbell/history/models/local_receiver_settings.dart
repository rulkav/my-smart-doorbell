class LocalReceiverSettings {
  const LocalReceiverSettings({required this.url, required this.token});

  final String url;
  final String token;

  bool get isConfigured => url.isNotEmpty && token.isNotEmpty;
}
