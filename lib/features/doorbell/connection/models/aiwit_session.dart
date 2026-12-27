import 'package:my_smart_door_bell/features/doorbell/recording/models/p2p_config.dart';

class AiwitSession {
  const AiwitSession({
    required this.id,
    required this.username,
    required this.clientId,
    required this.p2pConfig,
  });

  final String id;
  final String username;
  final String clientId;
  final P2pConfig p2pConfig;
}
