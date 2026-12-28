import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/models/aiwit_device.dart';
import 'package:my_smart_door_bell/features/doorbell/history/models/local_receiver_settings.dart';
import 'package:my_smart_door_bell/features/doorbell/history/services/local_receiver_client.dart';
import 'package:my_smart_door_bell/features/doorbell/home/models/camera_catalog.dart';
import 'package:my_smart_door_bell/features/doorbell/home/services/camera_catalog_service.dart';
import 'package:my_smart_door_bell/generated/locale_keys.g.dart';

class CameraRecordingSettingsScreen extends StatefulWidget {
  const CameraRecordingSettingsScreen({super.key});

  @override
  State<CameraRecordingSettingsScreen> createState() =>
      _CameraRecordingSettingsScreenState();
}

class _CameraRecordingSettingsScreenState
    extends State<CameraRecordingSettingsScreen> {
  final _client = LocalReceiverClient();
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

  Future<void> _edit(AiwitDevice device, String title) async {
    final saved = await _client.settings(
      cameraId: device.cameraId,
      cameraName: title,
    );
    String outputDir = saved.outputDir;
    if (saved.isConfigured) {
      try {
        outputDir = await _client.directory(saved);
      } catch (_) {
        // Keep the last path while the receiver is offline.
      }
    }
    if (!mounted) {
      return;
    }
    final url = TextEditingController(text: saved.url);
    final token = TextEditingController(text: saved.token);
    final directory = TextEditingController(text: outputDir);
    final result = await showDialog<LocalReceiverSettings>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(LocaleKeys.recording_settings_server_help.tr()),
              TextField(
                controller: url,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: LocaleKeys.recording_settings_receiver_url.tr(),
                  hintText: 'http://192.168.0.197:8765',
                ),
              ),
              TextField(
                controller: token,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: LocaleKeys.recording_settings_access_key.tr(),
                ),
              ),
              TextField(
                controller: directory,
                decoration: InputDecoration(
                  labelText: LocaleKeys.recording_settings_directory.tr(),
                  hintText: '/srv/doorbell-recorder/recordings',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(LocaleKeys.recording_settings_cancel.tr()),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(
              context,
              LocalReceiverSettings(
                cameraId: device.cameraId,
                cameraName: title,
                url: url.text.trim(),
                token: token.text.trim(),
                outputDir: directory.text.trim(),
              ),
            ),
            child: Text(LocaleKeys.recording_settings_save.tr()),
          ),
        ],
      ),
    );
    url.dispose();
    token.dispose();
    directory.dispose();
    if (result == null) {
      return;
    }
    try {
      if (!result.isConfigured) {
        throw const FormatException(
          'Receiver URL and access key are required.',
        );
      }
      final actualDir = result.outputDir.isEmpty
          ? await _client.directory(result)
          : await _client.saveDirectory(result, result.outputDir);
      await _client.save(
        LocalReceiverSettings(
          cameraId: result.cameraId,
          cameraName: result.cameraName,
          url: result.url,
          token: result.token,
          outputDir: actualDir,
        ),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(LocaleKeys.recording_settings_saved.tr())),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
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
              _cameraRow(_catalog?.doorbell, LocaleKeys.cameras_doorbell.tr()),
              _cameraRow(_catalog?.hall, LocaleKeys.cameras_hall.tr()),
            ],
          ),
  );

  Widget _cameraRow(AiwitDevice? device, String title) => ListTile(
    leading: const Icon(Icons.videocam_outlined),
    title: Text(title),
    subtitle: Text(
      device == null
          ? LocaleKeys.cameras_not_connected.tr()
          : LocaleKeys.recording_settings_camera_hint.tr(),
    ),
    trailing: device == null ? null : const Icon(Icons.chevron_right),
    onTap: device == null ? null : () => _edit(device, title),
  );
}
