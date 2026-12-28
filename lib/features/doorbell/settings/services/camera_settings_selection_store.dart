import 'package:my_smart_door_bell/features/doorbell/connection/models/aiwit_device.dart';

class CameraSettingsSelection {
  const CameraSettingsSelection({required this.device, required this.title});

  final AiwitDevice device;
  final String title;
}

/// Passes the selected camera to a parameterless settings page.
class CameraSettingsSelectionStore {
  CameraSettingsSelection? _selection;

  void select(CameraSettingsSelection selection) => _selection = selection;

  CameraSettingsSelection? get current => _selection;
}
