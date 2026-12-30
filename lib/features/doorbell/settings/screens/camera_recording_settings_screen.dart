import 'package:easy_localization/easy_localization.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:my_smart_door_bell/common/di/injector_module.dart';
import 'package:my_smart_door_bell/common/router.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/models/aiwit_device.dart';
import 'package:my_smart_door_bell/features/doorbell/home/models/camera_catalog.dart';
import 'package:my_smart_door_bell/features/doorbell/home/services/camera_catalog_service.dart';
import 'package:my_smart_door_bell/features/doorbell/settings/services/camera_settings_selection_store.dart';
import 'package:my_smart_door_bell/generated/locale_keys.g.dart';

class CameraRecordingSettingsScreen extends StatefulWidget {
  const CameraRecordingSettingsScreen({super.key});

  @override
  State<CameraRecordingSettingsScreen> createState() =>
      _CameraRecordingSettingsScreenState();
}

class _CameraRecordingSettingsScreenState
    extends State<CameraRecordingSettingsScreen> {
  CameraCatalog? _catalog;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final catalog = await CameraCatalogService().load();
      if (mounted) {
        setState(() => _catalog = catalog);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = error.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  void _openCamera(AiwitDevice device, String title, String folder) {
    final session = _catalog?.session;
    if (session == null) {
      return;
    }
    InjectorModule.locator<CameraSettingsSelectionStore>().select(
      CameraSettingsSelection(
        device: device,
        session: session,
        title: title,
        folder: folder,
      ),
    );
    context.push(cameraRecordingSettingsRoute);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(LocaleKeys.recording_settings_title.tr()),
      actions: [
        IconButton(
          onPressed: _load,
          icon: const Icon(Icons.refresh),
          tooltip: LocaleKeys.cameras_refresh.tr(),
        ),
      ],
    ),
    body: _loading
        ? const Center(child: CircularProgressIndicator())
        : ListView(
            children: [
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(_error!),
                ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(LocaleKeys.recording_settings_intro.tr()),
              ),
              _cameraRow(
                _catalog?.doorbell,
                LocaleKeys.cameras_doorbell.tr(),
                'doorbell',
              ),
              _cameraRow(
                _catalog?.hall,
                LocaleKeys.cameras_hall.tr(),
                'livingRoom',
              ),
            ],
          ),
  );

  Widget _cameraRow(AiwitDevice? device, String title, String folder) =>
      ListTile(
        leading: const Icon(Icons.videocam_outlined),
        title: Text(title),
        subtitle: Text(
          device == null
              ? LocaleKeys.cameras_not_connected.tr()
              : LocaleKeys.recording_settings_camera_hint.tr(),
        ),
        trailing: device == null ? null : const Icon(Icons.chevron_right),
        onTap: device == null ? null : () => _openCamera(device, title, folder),
      );
}
