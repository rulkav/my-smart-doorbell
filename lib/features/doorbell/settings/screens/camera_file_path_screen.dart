import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:my_smart_door_bell/common/di/injector_module.dart';
import 'package:my_smart_door_bell/features/doorbell/history/models/local_receiver_settings.dart';
import 'package:my_smart_door_bell/features/doorbell/history/services/local_receiver_client.dart';
import 'package:my_smart_door_bell/features/doorbell/settings/models/receiver_defaults.dart';
import 'package:my_smart_door_bell/features/doorbell/settings/services/camera_settings_selection_store.dart';
import 'package:my_smart_door_bell/generated/locale_keys.g.dart';

class CameraFilePathScreen extends StatefulWidget {
  const CameraFilePathScreen({super.key});

  @override
  State<CameraFilePathScreen> createState() => _CameraFilePathScreenState();
}

class _CameraFilePathScreenState extends State<CameraFilePathScreen> {
  final _client = LocalReceiverClient();
  final _formKey = GlobalKey<FormState>();
  final _directory = TextEditingController();
  late final CameraSettingsSelection? _selection =
      InjectorModule.locator<CameraSettingsSelectionStore>().current;
  LocalReceiverSettings? _saved;
  ReceiverDefaults? _defaults;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _directory.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final selection = _selection;
    if (selection == null) {
      setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final defaults = await ReceiverDefaults.load();
      final saved = await _client.settings(
        cameraId: selection.device.cameraId,
        cameraName: selection.title,
      );
      var directory = saved.outputDir;
      String? warning;
      if (saved.isConfigured) {
        try {
          directory = await _client.directory(saved);
        } catch (_) {
          warning = LocaleKeys.recording_settings_load_failed.tr();
        }
      }
      if (mounted) {
        _saved = saved;
        _defaults = defaults;
        _directory.text = directory.isEmpty
            ? defaults.directoryFor(selection.folder)
            : directory;
        setState(() => _error = warning);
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

  Future<void> _save() async {
    final saved = _saved;
    if (saved == null ||
        !saved.isConfigured ||
        !_formKey.currentState!.validate()) {
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final actual = await _client.saveDirectory(saved, _directory.text.trim());
      await _client.save(
        LocalReceiverSettings(
          cameraId: saved.cameraId,
          cameraName: saved.cameraName,
          url: saved.url,
          token: saved.token,
          outputDir: actual,
        ),
      );
      if (mounted) {
        _directory.text = actual;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(LocaleKeys.recording_settings_saved.tr())),
        );
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = error.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(LocaleKeys.recording_settings_path_title.tr())),
    body: _loading
        ? const Center(child: CircularProgressIndicator())
        : _selection == null
        ? Center(child: Text(LocaleKeys.recording_settings_no_camera.tr()))
        : SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: Form(
                  key: _formKey,
                  child: ListView(
                    padding: const EdgeInsets.all(24),
                    children: [
                      Text(LocaleKeys.recording_settings_path_intro.tr()),
                      const SizedBox(height: 20),
                      TextFormField(
                        controller: _directory,
                        textInputAction: TextInputAction.done,
                        onFieldSubmitted: (_) => _save(),
                        decoration: InputDecoration(
                          labelText: LocaleKeys.recording_settings_directory
                              .tr(),
                          hintText: _defaults?.directoryFor(_selection.folder),
                          border: const OutlineInputBorder(),
                          helperText: LocaleKeys
                              .recording_settings_directory_help
                              .tr(),
                          helperMaxLines: 2,
                        ),
                        validator: (value) =>
                            value != null && value.trim().startsWith('/')
                            ? null
                            : LocaleKeys.recording_settings_invalid_directory
                                  .tr(),
                      ),
                      if (_saved?.isConfigured != true) ...[
                        const SizedBox(height: 16),
                        Text(LocaleKeys.recording_settings_connect_first.tr()),
                      ],
                      if (_error != null) ...[
                        const SizedBox(height: 16),
                        Text(
                          _error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ],
                      const SizedBox(height: 28),
                      FilledButton.icon(
                        onPressed: _saving || _saved?.isConfigured != true
                            ? null
                            : _save,
                        icon: _saving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.save_outlined),
                        label: Text(LocaleKeys.recording_settings_save.tr()),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
  );
}
