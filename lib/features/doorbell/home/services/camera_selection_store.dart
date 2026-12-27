import 'package:my_smart_door_bell/features/doorbell/home/models/camera_catalog.dart';

/// Hands the chosen camera to the next camera screen without route arguments.
class CameraSelectionStore {
  CameraSelection? _pending;
  bool _settingsRequested = false;

  void select(CameraSelection selection) {
    _pending = selection;
    _settingsRequested = false;
  }

  void requestSettings() {
    _pending = null;
    _settingsRequested = true;
  }

  bool takeSettingsRequest() {
    final requested = _settingsRequested;
    _settingsRequested = false;
    return requested;
  }

  CameraSelection? take() {
    final selection = _pending;
    _pending = null;
    return selection;
  }

  void clear() {
    _pending = null;
    _settingsRequested = false;
  }
}
