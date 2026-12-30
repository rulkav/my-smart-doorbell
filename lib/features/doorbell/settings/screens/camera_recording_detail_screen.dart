import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:my_smart_door_bell/common/di/injector_module.dart';
import 'package:my_smart_door_bell/features/doorbell/history/models/local_receiver_settings.dart';
import 'package:my_smart_door_bell/features/doorbell/history/services/local_receiver_client.dart';
import 'package:my_smart_door_bell/features/doorbell/notifications/ring_notifications.dart';
import 'package:my_smart_door_bell/features/doorbell/settings/models/receiver_defaults.dart';
import 'package:my_smart_door_bell/features/doorbell/settings/screens/doorbell_camera_settings_screen.dart';
import 'package:my_smart_door_bell/features/doorbell/settings/services/camera_settings_selection_store.dart';
import 'package:my_smart_door_bell/generated/locale_keys.g.dart';

class CameraRecordingDetailScreen extends StatefulWidget {
  const CameraRecordingDetailScreen({super.key});

  @override
  State<CameraRecordingDetailScreen> createState() =>
      _CameraRecordingDetailScreenState();
}

class _CameraRecordingDetailScreenState
    extends State<CameraRecordingDetailScreen> {
  final _client = LocalReceiverClient();
  final _formKey = GlobalKey<FormState>();
  final _url = TextEditingController();
  final _token = TextEditingController();
  final _directory = TextEditingController();
  final _pairCode = TextEditingController();
  late final CameraSettingsSelection? _selection =
      InjectorModule.locator<CameraSettingsSelectionStore>().current;
  bool _loading = true;
  bool _saving = false;
  bool _showToken = false;
  bool _pairing = false;
  bool _autoConnecting = false;
  String? _error;
  ReceiverDefaults? _defaults;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _url.dispose();
    _token.dispose();
    _directory.dispose();
    _pairCode.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final selection = _selection;
    if (selection == null) {
      setState(() => _loading = false);
      return;
    }
    try {
      final defaults = await ReceiverDefaults.load();
      final saved = await _client.settings(
        cameraId: selection.device.cameraId,
        cameraName: selection.title,
      );
      var directory = saved.outputDir;
      String? error;
      if (saved.isConfigured) {
        try {
          directory = await _client.directory(saved);
        } catch (_) {
          error = LocaleKeys.recording_settings_load_failed.tr();
        }
      }
      if (!mounted) {
        return;
      }
      _defaults = defaults;
      _url.text = saved.url.isEmpty ? defaults.url : saved.url;
      _token.text = saved.token;
      _directory.text = directory.isEmpty
          ? defaults.directoryFor(selection.folder)
          : directory;
      setState(() => _error = error);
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
    final selection = _selection;
    if (selection == null || !_formKey.currentState!.validate()) {
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final settings = LocalReceiverSettings(
        cameraId: selection.device.cameraId,
        cameraName: selection.title,
        url: _url.text.trim(),
        token: _token.text.trim(),
        outputDir: _directory.text.trim(),
      );
      final actualDir = await _client.saveDirectory(
        settings,
        settings.outputDir,
      );
      await _client.save(
        LocalReceiverSettings(
          cameraId: settings.cameraId,
          cameraName: settings.cameraName,
          url: settings.url,
          token: settings.token,
          outputDir: actualDir,
        ),
      );
      await RingNotifications.instance.syncRegistration();
      if (mounted) {
        _directory.text = actualDir;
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

  Future<void> _pair() async {
    final selection = _selection;
    if (selection == null) {
      return;
    }
    final url = _url.text.trim();
    final uri = Uri.tryParse(url);
    final code = _pairCode.text.trim();
    if (uri == null ||
        !uri.hasAuthority ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      setState(() => _error = LocaleKeys.recording_settings_invalid_url.tr());
      return;
    }
    if (!RegExp(r'^\d{8}$').hasMatch(code)) {
      setState(() => _error = LocaleKeys.recording_settings_invalid_code.tr());
      return;
    }
    setState(() {
      _pairing = true;
      _error = null;
    });
    try {
      final token = await _client.pair(url, code);
      final settings = LocalReceiverSettings(
        cameraId: selection.device.cameraId,
        cameraName: selection.title,
        url: url,
        token: token,
        outputDir: _directory.text.trim(),
      );
      await _client.save(settings);
      final directory = await _client.directory(settings);
      await _client.save(
        LocalReceiverSettings(
          cameraId: settings.cameraId,
          cameraName: settings.cameraName,
          url: settings.url,
          token: settings.token,
          outputDir: directory,
        ),
      );
      if (mounted) {
        _token.text = token;
        _directory.text = directory;
        _pairCode.clear();
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(LocaleKeys.recording_settings_paired.tr())),
        );
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = error.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _pairing = false);
      }
    }
  }

  Future<void> _autoConnect() async {
    final selection = _selection;
    if (selection == null) {
      return;
    }
    setState(() {
      _autoConnecting = true;
      _error = null;
    });
    try {
      final settings = await _client.autoSetup(
        cameraId: selection.device.cameraId,
        cameraName: selection.title,
        fallbackUrl: _defaults?.url ?? _url.text.trim(),
      );
      if (mounted) {
        _url.text = settings.url;
        _token.text = settings.token;
        _directory.text = settings.outputDir;
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(LocaleKeys.recording_settings_paired.tr())),
        );
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = error.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _autoConnecting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final selection = _selection;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          selection?.title ?? LocaleKeys.recording_settings_title.tr(),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : selection == null
          ? Center(child: Text(LocaleKeys.recording_settings_no_camera.tr()))
          : SafeArea(
              child: Form(
                key: _formKey,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: ListView(
                      padding: const EdgeInsets.all(24),
                      children: [
                        if (selection.folder == 'doorbell') ...[
                          ListTile(
                            leading: const Icon(Icons.tune),
                            title: const Text('Doorbell Camera Settings'),
                            subtitle: const Text(
                              'Motion, zones and device information',
                            ),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => Navigator.of(context).push<void>(
                              MaterialPageRoute<void>(
                                builder: (_) => DoorbellCameraSettingsScreen(
                                  selection: selection,
                                ),
                              ),
                            ),
                          ),
                          const Divider(),
                        ],
                        Text(LocaleKeys.recording_settings_server_help.tr()),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: _autoConnecting ? null : _autoConnect,
                          icon: _autoConnecting
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.wifi_find),
                          label: Text(
                            LocaleKeys.recording_settings_auto_connect.tr(),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(LocaleKeys.recording_settings_auto_help.tr()),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: _defaults == null
                              ? null
                              : () {
                                  _url.text = _defaults!.url;
                                  _directory.text = _defaults!.directoryFor(
                                    selection.folder,
                                  );
                                },
                          icon: const Icon(Icons.dns_outlined),
                          label: Text(
                            LocaleKeys.recording_settings_use_homedroid.tr(),
                          ),
                        ),
                        const SizedBox(height: 24),
                        TextFormField(
                          controller: _url,
                          keyboardType: TextInputType.url,
                          textInputAction: TextInputAction.next,
                          decoration: InputDecoration(
                            labelText: LocaleKeys
                                .recording_settings_receiver_url
                                .tr(),
                            hintText: _defaults?.url,
                            border: const OutlineInputBorder(),
                          ),
                          validator: (value) {
                            final uri = Uri.tryParse(value?.trim() ?? '');
                            return uri != null &&
                                    uri.hasAuthority &&
                                    (uri.scheme == 'http' ||
                                        uri.scheme == 'https')
                                ? null
                                : LocaleKeys.recording_settings_invalid_url
                                      .tr();
                          },
                        ),
                        const SizedBox(height: 8),
                        Text(LocaleKeys.recording_settings_url_help.tr()),
                        const SizedBox(height: 20),
                        TextFormField(
                          controller: _token,
                          obscureText: !_showToken,
                          textInputAction: TextInputAction.next,
                          decoration: InputDecoration(
                            labelText: LocaleKeys.recording_settings_access_key
                                .tr(),
                            border: const OutlineInputBorder(),
                            suffixIcon: IconButton(
                              tooltip: _showToken
                                  ? LocaleKeys.recording_settings_hide_key.tr()
                                  : LocaleKeys.recording_settings_show_key.tr(),
                              icon: Icon(
                                _showToken
                                    ? Icons.visibility_off
                                    : Icons.visibility,
                              ),
                              onPressed: () =>
                                  setState(() => _showToken = !_showToken),
                            ),
                          ),
                          validator: (value) =>
                              value == null || value.trim().isEmpty
                              ? LocaleKeys.recording_settings_key_required.tr()
                              : null,
                        ),
                        const SizedBox(height: 8),
                        Text(LocaleKeys.recording_settings_key_help.tr()),
                        const SizedBox(height: 4),
                        SelectableText(
                          LocaleKeys.recording_settings_key_path.tr(),
                        ),
                        if (_token.text.isNotEmpty)
                          Text(LocaleKeys.recording_settings_key_saved.tr()),
                        const SizedBox(height: 16),
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  LocaleKeys.recording_settings_pair_title.tr(),
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  LocaleKeys.recording_settings_pair_help.tr(),
                                ),
                                const SizedBox(height: 8),
                                const SelectableText(
                                  'http://127.0.0.1:8765/pair',
                                ),
                                const SizedBox(height: 12),
                                TextField(
                                  controller: _pairCode,
                                  keyboardType: TextInputType.number,
                                  maxLength: 8,
                                  decoration: InputDecoration(
                                    labelText: LocaleKeys
                                        .recording_settings_pair_code
                                        .tr(),
                                    border: const OutlineInputBorder(),
                                  ),
                                ),
                                OutlinedButton.icon(
                                  onPressed: _pairing ? null : _pair,
                                  icon: _pairing
                                      ? const SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(Icons.link),
                                  label: Text(
                                    LocaleKeys.recording_settings_pair_action
                                        .tr(),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                        TextFormField(
                          controller: _directory,
                          textInputAction: TextInputAction.done,
                          onFieldSubmitted: (_) => _save(),
                          decoration: InputDecoration(
                            labelText: LocaleKeys.recording_settings_directory
                                .tr(),
                            hintText: _defaults?.directoryFor(selection.folder),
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
                        if (_error != null) ...[
                          const SizedBox(height: 20),
                          Text(
                            _error!,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ],
                        const SizedBox(height: 28),
                        FilledButton.icon(
                          onPressed: _saving ? null : _save,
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
}
