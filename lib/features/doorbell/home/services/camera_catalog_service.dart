import 'package:my_smart_door_bell/features/doorbell/connection/services/aiwit_api.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/services/p2p_client_id_store.dart';
import 'package:my_smart_door_bell/features/doorbell/home/models/camera_catalog.dart';

class CameraCatalogService {
  CameraCatalogService({AiwitApi? api, P2pClientIdStore? connectionStore})
    : _api = api ?? AiwitApi(),
      _connectionStore = connectionStore ?? P2pClientIdStore();

  final AiwitApi _api;
  final P2pClientIdStore _connectionStore;

  Future<CameraCatalog?> load() async {
    final clientId = await _connectionStore.readOrCreate();
    final credentials = await _connectionStore.readCredentials();
    if (credentials.email.trim().isEmpty || credentials.password.isEmpty) {
      return null;
    }
    final session = await _api.signIn(
      email: credentials.email,
      password: credentials.password,
      clientId: clientId,
    );
    final devices = await _api.devices(session);
    final savedId = await _connectionStore.readCameraId();
    return CameraCatalog.fromDevices(
      session: session,
      devices: devices,
      savedCameraId: savedId,
    );
  }
}
