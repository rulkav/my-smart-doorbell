import 'package:material_ui/material_ui.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/models/aiwit_battery.dart';
import 'package:my_smart_door_bell/features/doorbell/history/models/local_receiver_settings.dart';
import 'package:my_smart_door_bell/features/doorbell/history/services/local_receiver_client.dart';
import 'package:my_smart_door_bell/features/doorbell/settings/models/receiver_defaults.dart';
import 'package:my_smart_door_bell/features/doorbell/settings/screens/detection_zone_screen.dart';
import 'package:my_smart_door_bell/features/doorbell/settings/services/camera_settings_selection_store.dart';
import 'package:my_smart_door_bell/features/doorbell/settings/services/doorbell_device_settings_service.dart';

class DoorbellCameraSettingsScreen extends StatefulWidget {
  const DoorbellCameraSettingsScreen({required this.selection, super.key});

  final CameraSettingsSelection selection;

  @override
  State<DoorbellCameraSettingsScreen> createState() =>
      _DoorbellCameraSettingsScreenState();
}

class _DoorbellCameraSettingsScreenState
    extends State<DoorbellCameraSettingsScreen> {
  final _service = DoorbellDeviceSettingsService();
  final _receiver = LocalReceiverClient();
  LocalReceiverSettings? _receiverSettings;
  int? _historyDays;
  bool? _recordAudio;
  String? _historyError;
  bool _historySaving = false;
  DoorbellDeviceSettings? _settings;
  List<Map<String, dynamic>>? _shares;
  String? _error;
  bool _loading = true;
  bool _saving = false;
  double? _draftSensitivity;

  @override
  void initState() {
    super.initState();
    _load();
    _loadHistory();
  }

  Future<void> _loadHistory() async {
    try {
      var settings = await _receiver.settings(
        cameraId: widget.selection.device.cameraId,
        cameraName: widget.selection.title,
      );
      if (!settings.isConfigured) {
        throw StateError('Connect this camera to the local receiver first.');
      }
      late final ({int days, bool recordAudio}) history;
      try {
        history = await _receiver.historySettings(settings);
      } catch (_) {
        final defaults = await ReceiverDefaults.load();
        settings = await _receiver.autoSetup(
          cameraId: widget.selection.device.cameraId,
          cameraName: widget.selection.title,
          fallbackUrl: defaults.url,
        );
        history = await _receiver.historySettings(settings);
      }
      if (mounted) {
        setState(() {
          _receiverSettings = settings;
          _historyDays = history.days;
          _recordAudio = history.recordAudio;
          _historyError = null;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() => _historyError = error.toString());
      }
    }
  }

  Future<void> _saveHistory(int days, bool recordAudio) async {
    final settings = _receiverSettings;
    if (settings == null || _historySaving) {
      return;
    }
    setState(() => _historySaving = true);
    try {
      final confirmed = await _receiver.saveHistorySettings(
        settings,
        days: days,
        recordAudio: recordAudio,
      );
      if (mounted) {
        setState(() {
          _historyDays = confirmed.days;
          _recordAudio = confirmed.recordAudio;
          _historyError = null;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() => _historyError = error.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _historySaving = false);
      }
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final selection = widget.selection;
      final settings = await _service.load(
        selection.session,
        selection.device.cameraId,
      );
      if (mounted) {
        setState(() => _settings = settings);
      }
      try {
        final shares = await _service.loadSharing(
          selection.session,
          selection.device.cameraId,
        );
        if (mounted) {
          setState(() => _shares = shares);
        }
      } catch (_) {
        // Sharing has its own unavailable state; motion controls can still load.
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

  Future<void> _writeProperty(String key, int value) async {
    await _writeProperties({key: value});
  }

  Future<void> _writeProperties(Map<String, int> values) async {
    if (_saving) {
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final selection = widget.selection;
      final confirmed = await _service.setProperties(
        selection.session,
        selection.device.cameraId,
        values,
      );
      if (mounted) {
        setState(() => _settings = confirmed);
      }
    } catch (error) {
      if (mounted) {
        await _load();
        if (mounted) {
          setState(() => _error = error.toString());
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _draftSensitivity = null;
        });
      }
    }
  }

  Future<void> _writeAlert(int bit, bool enabled) async {
    final flags = _settings?.noticeType;
    if (_saving || flags == null) {
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final selection = widget.selection;
      final normalized = flags == 255 ? 3 : flags & 3;
      final target = enabled ? normalized | bit : normalized & ~bit;
      final confirmed = await _service.setNotification(
        selection.session,
        selection.device.cameraId,
        target,
      );
      if (mounted) {
        setState(() => _settings = confirmed);
      }
    } catch (error) {
      if (mounted) {
        await _load();
        if (mounted) {
          setState(() => _error = error.toString());
        }
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  void _changeMotion(bool enabled) {
    final current = _settings?.pir;
    if (current == null) {
      return;
    }
    final human = (current & 128) != 0;
    _writeProperties({
      'PIR': enabled ? (human ? 130 : 2) : 0,
      if (_settings!.has('motion_enable'))
        'motion_enable': enabled && human ? 1 : 0,
    });
  }

  void _changeHuman(bool enabled) {
    final current = _settings?.pir;
    if (current == null) {
      return;
    }
    _writeProperties({
      'PIR': enabled ? 130 : (current & 2),
      if (_settings!.has('motion_enable')) 'motion_enable': enabled ? 1 : 0,
    });
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 4,
    child: Scaffold(
      appBar: AppBar(
        title: Text(widget.selection.device.name),
        actions: [
          IconButton(
            onPressed: _saving ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
        bottom: const TabBar(
          isScrollable: true,
          tabs: [
            Tab(text: 'Info'),
            Tab(text: 'More Settings'),
            Tab(text: 'Device Sharing'),
            Tab(text: 'History'),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _settings == null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_error ?? 'Camera settings unavailable.'),
                  TextButton(onPressed: _load, child: const Text('Retry')),
                ],
              ),
            )
          : Column(
              children: [
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      _error!,
                      style: const TextStyle(color: Colors.red),
                    ),
                  ),
                if (_saving) const LinearProgressIndicator(),
                Expanded(
                  child: TabBarView(
                    children: [_info(), _motion(), _sharing(), _history()],
                  ),
                ),
              ],
            ),
    ),
  );

  Widget _info() {
    final settings = _settings!;
    final device = widget.selection.device;
    final battery =
        device.battery ??
        AiwitBattery.fromRaw(settings.number('battery_level'));
    return ListView(
      children: [
        _detail('Battery', battery == null ? null : '${battery.percent}%'),
        _detail(
          'Wi-Fi signal',
          device.signalDbm == null ? null : '${device.signalDbm} dBm',
        ),
        _detail('Doorbell Ringer Volume', settings.label('ring_volume')),
        _detail('Time Zone', settings.label('timezone')),
        _detail('Serial Number', device.cameraId),
        _detail('MAC Address', settings.label('mac')),
        _detail('Firmware', settings.label('firmware_ver')),
        _detail('MCU', settings.label('mcu_ver')),
      ],
    );
  }

  Widget _detail(String title, String? value) {
    final display = value == null || value.isEmpty ? '—' : value;
    if (display.length > 24) {
      return ListTile(title: Text(title), subtitle: SelectableText(display));
    }
    return ListTile(title: Text(title), trailing: Text(display));
  }

  Widget _motion() {
    final settings = _settings!;
    final pir = settings.pir;
    final sensitivity = settings.number('nn_sens');
    return ListView(
      children: [
        if (pir != null && settings.supportsGridPir) ...[
          SwitchListTile(
            title: const Text('Motion Detection'),
            value: settings.motionDetection!,
            onChanged: _saving ? null : _changeMotion,
          ),
          SwitchListTile(
            title: const Text('Human Detection'),
            value: settings.humanDetection!,
            onChanged: _saving ? null : _changeHuman,
          ),
        ],
        if (settings.noticeType != null) ...[
          SwitchListTile(
            title: const Text('Motion Alert'),
            value: settings.motionAlert!,
            onChanged: _saving ? null : (value) => _writeAlert(2, value),
          ),
          SwitchListTile(
            title: const Text('Ring Alert'),
            value: settings.ringAlert!,
            onChanged: _saving ? null : (value) => _writeAlert(1, value),
          ),
        ],
        if (settings.has('nn_label'))
          SwitchListTile(
            title: const Text('Human Bounding Box'),
            value: settings.number('nn_label') == 1,
            onChanged: _saving
                ? null
                : (value) => _writeProperty('nn_label', value ? 1 : 0),
          ),
        if (sensitivity != null) ...[
          ListTile(
            title: const Text('Human Detection Accuracy'),
            subtitle: Text(
              'Sensitivity ${_draftSensitivity?.round() ?? sensitivity}',
            ),
          ),
          Slider(
            min: 15,
            max: 50,
            divisions: 35,
            value: (_draftSensitivity ?? sensitivity.toDouble()).clamp(15, 50),
            onChanged: _saving
                ? null
                : (value) => setState(() => _draftSensitivity = value),
            onChangeEnd: _saving
                ? null
                : (value) => _writeProperty('nn_sens', value.round()),
          ),
        ],
        ListTile(
          title: const Text('Human Detection Zones'),
          trailing: const Icon(Icons.chevron_right),
          onTap: _saving
              ? null
              : () async {
                  await Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          DetectionZoneScreen(selection: widget.selection),
                    ),
                  );
                  if (mounted) {
                    await _load();
                  }
                },
        ),
      ],
    );
  }

  Widget _sharing() {
    final shares = _shares;
    return ListView(
      children: [
        ListTile(
          title: const Text('Owner'),
          subtitle: Text(widget.selection.session.username),
        ),
        if (shares == null)
          const ListTile(title: Text('Sharing information is unavailable.'))
        else if (shares.isEmpty)
          const ListTile(title: Text('Not Shared'))
        else
          for (final share in shares)
            ListTile(
              leading: const Icon(Icons.person_outline),
              title: Text(
                (share['email'] ??
                        share['username'] ??
                        share['account'] ??
                        'Shared account')
                    .toString(),
              ),
            ),
      ],
    );
  }

  Widget _history() => ListView(
    children: [
      if (_historyError != null)
        ListTile(
          title: Text(_historyError!),
          trailing: IconButton(
            onPressed: _loadHistory,
            icon: const Icon(Icons.refresh),
          ),
        ),
      if (_historyDays != null && _recordAudio != null) ...[
        SwitchListTile(
          title: const Text('Record sound'),
          subtitle: const Text('Add camera audio to new recordings.'),
          value: _recordAudio!,
          onChanged: _historySaving
              ? null
              : (value) => _saveHistory(_historyDays!, value),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Keep video for',
                      style: TextStyle(fontSize: 16),
                    ),
                  ),
                  DropdownButton<int>(
                    value: _historyDays,
                    style: const TextStyle(
                      fontSize: 14,
                      color: Colors.black,
                      fontStyle: FontStyle.normal,
                    ),
                    items: const [1, 3, 7, 10, 14, 30, 60, 90, 180, 365]
                        .map(
                          (days) => DropdownMenuItem(
                            value: days,
                            child: Text('$days days'),
                          ),
                        )
                        .toList(),
                    onChanged: _historySaving
                        ? null
                        : (days) {
                            if (days != null) {
                              _saveHistory(days, _recordAudio!);
                            }
                          },
                  ),
                ],
              ),
              const Text(
                'Older recordings and event data are deleted from the receiver disk.',
                style: TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
      ],
      if (_historySaving) const LinearProgressIndicator(),
    ],
  );
}
