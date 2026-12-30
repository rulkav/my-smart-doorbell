import 'package:my_smart_door_bell/features/doorbell/connection/models/aiwit_device.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/models/aiwit_session.dart';

class CameraSettingsSelection {
  const CameraSettingsSelection({
    required this.device,
    required this.session,
    required this.title,
    required this.folder,
  });

  final AiwitDevice device;
  final AiwitSession session;
  final String title;
  final String folder;
}

/// Passes the selected camera to a parameterless settings page.
class CameraSettingsSelectionStore {
  CameraSettingsSelection? _selection;

  void select(CameraSettingsSelection selection) => _selection = selection;

  CameraSettingsSelection? get current => _selection;
}
