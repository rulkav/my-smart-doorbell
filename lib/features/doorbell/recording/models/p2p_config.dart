class P2pConfig {
  const P2pConfig({
    required this.p2pServer,
    required this.p2pPort,
    required this.stunServer,
    required this.stunPort,
    required this.encrypt,
    required this.useKcp,
  });

  const P2pConfig.defaults()
    : p2pServer = '47.245.120.253',
      p2pPort = 17051,
      stunServer = '47.107.28.145',
      stunPort = 17051,
      encrypt = false,
      useKcp = false;

  final String p2pServer;
  final int p2pPort;
  final String stunServer;
  final int stunPort;
  final bool encrypt;
  final bool useKcp;
}
