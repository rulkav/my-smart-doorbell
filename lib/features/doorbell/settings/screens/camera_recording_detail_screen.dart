import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:my_smart_door_bell/common/di/injector_module.dart';
import 'package:my_smart_door_bell/features/doorbell/settings/screens/camera_connection_screen.dart';
import 'package:my_smart_door_bell/features/doorbell/settings/screens/camera_file_path_screen.dart';
import 'package:my_smart_door_bell/features/doorbell/settings/screens/doorbell_camera_settings_screen.dart';
import 'package:my_smart_door_bell/features/doorbell/settings/services/camera_settings_selection_store.dart';
import 'package:my_smart_door_bell/generated/locale_keys.g.dart';

class CameraRecordingDetailScreen extends StatelessWidget {
  const CameraRecordingDetailScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final selection =
        InjectorModule.locator<CameraSettingsSelectionStore>().current;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          selection?.title ?? LocaleKeys.recording_settings_title.tr(),
        ),
      ),
      body: selection == null
          ? Center(child: Text(LocaleKeys.recording_settings_no_camera.tr()))
          : ListView(
              children: [
                ListTile(
                  leading: const Icon(Icons.wifi_find),
                  title: Text(LocaleKeys.recording_settings_connect_title.tr()),
                  subtitle: Text(
                    LocaleKeys.recording_settings_connect_hint.tr(),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => const CameraConnectionScreen(),
                    ),
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.folder_outlined),
                  title: Text(LocaleKeys.recording_settings_path_title.tr()),
                  subtitle: Text(LocaleKeys.recording_settings_path_hint.tr()),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => const CameraFilePathScreen(),
                    ),
                  ),
                ),
                if (selection.folder == 'doorbell')
                  ListTile(
                    leading: const Icon(Icons.tune),
                    title: Text(
                      LocaleKeys.recording_settings_device_title.tr(),
                    ),
                    subtitle: Text(
                      LocaleKeys.recording_settings_device_hint.tr(),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            DoorbellCameraSettingsScreen(selection: selection),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}
