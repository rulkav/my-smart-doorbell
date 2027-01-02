import 'dart:async';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:my_smart_door_bell/common/di/injector_module.dart';
import 'package:my_smart_door_bell/common/router.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/models/aiwit_device.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/models/aiwit_session.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/services/aiwit_api.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/services/p2p_client_id_store.dart';
import 'package:my_smart_door_bell/features/doorbell/history/models/doorbell_event.dart';
import 'package:my_smart_door_bell/features/doorbell/history/services/doorbell_events_store.dart';
import 'package:my_smart_door_bell/features/doorbell/home/models/camera_catalog.dart';
import 'package:my_smart_door_bell/features/doorbell/home/services/camera_selection_store.dart';
import 'package:my_smart_door_bell/features/doorbell/home/widgets/doorbell_intro.dart';
import 'package:my_smart_door_bell/features/doorbell/live_preview/screens/live_video_screen.dart';
import 'package:my_smart_door_bell/features/doorbell/notifications/ring_notifications.dart';
import 'package:my_smart_door_bell/features/doorbell/recording/models/p2p_config.dart';
import 'package:my_smart_door_bell/features/doorbell/recording/services/doorbell_recorder.dart';
import 'package:my_smart_door_bell/generated/locale_keys.g.dart';

class DoorbellScreen extends StatefulWidget {
  const DoorbellScreen({super.key});

  @override
  State<DoorbellScreen> createState() => _DoorbellScreenState();
}

class _DoorbellScreenState extends State<DoorbellScreen> {
  static const _p2pChannel = MethodChannel('smart_doorbell/p2p');
  CameraSelection? _selection;
  final _account = TextEditingController();
  final _password = TextEditingController();
  final _clientId = TextEditingController();
  final _cameraId = TextEditingController();
  final _connectionStore = P2pClientIdStore();
  DoorbellRecorder? _recorder;
  File? _recording;
  AiwitSession? _session;
  List<AiwitDevice> _devices = const [];
  String? _error;
  var _working = true;
  var _showSettings = false;
  var _settingsRequested = false;
  var _passwordVisible = false;
  StreamSubscription<DoorbellEvent>? _deviceEventSubscription;

  DoorbellEventsStore get _eventsStore =>
      InjectorModule.locator<DoorbellEventsStore>();

  @override
  void initState() {
    super.initState();
    final selectionStore = InjectorModule.locator<CameraSelectionStore>();
    _settingsRequested = selectionStore.takeSettingsRequest();
    final selection = selectionStore.take();
    _selection = selection;
    if (selection != null) {
      _session = selection.catalog.session;
      _devices = selection.catalog.devices;
      _cameraId.text = selection.device.cameraId;
    }
    unawaited(_loadConnection());
  }

  Future<void> _loadConnection() async {
    try {
      final clientId = await _connectionStore.readOrCreate();
      final credentials = await _connectionStore.readCredentials();
      final savedCameraId = await _connectionStore.readCameraId();
      if (mounted) {
        setState(() {
          _clientId.text = clientId;
          _account.text = credentials.email;
          _password.text = credentials.password;
          if (_cameraId.text.isEmpty) {
            _cameraId.text = savedCameraId ?? '';
          }
        });
        final hasConnection =
            credentials.email.trim().isNotEmpty &&
            credentials.password.isNotEmpty &&
            _cameraId.text.trim().isNotEmpty;
        if (hasConnection && !_settingsRequested) {
          await _toggle();
        } else {
          setState(() {
            _working = false;
            _showSettings = true;
          });
        }
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _working = false;
          _showSettings = true;
          _error = 'Could not load saved connection: $error';
        });
      }
    }
  }

  @override
  void dispose() {
    _deviceEventSubscription?.cancel();
    _recorder?.stop().ignore();
    _account.dispose();
    _password.dispose();
    _clientId.dispose();
    _cameraId.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    setState(() {
      _working = true;
      _error = null;
    });
    var openedLiveView = false;
    try {
      if (_cameraId.text.trim().isNotEmpty) {
        await _connectionStore.writeCameraId(_cameraId.text);
      }
      if (_recorder?.isRecording ?? false) {
        await _recorder!.stop();
      } else {
        await _ensureSession();
        if (Platform.isAndroid) {
          final p2p = _session?.p2pConfig ?? const P2pConfig.defaults();
          await _p2pChannel.invokeMethod<void>('start', {
            'clientId': _clientId.text,
            'p2pServer': p2p.p2pServer,
            'p2pPort': p2p.p2pPort,
            'stunServer': p2p.stunServer,
            'stunPort': p2p.stunPort,
            'encrypt': p2p.encrypt,
          });
          await _p2pChannel.invokeMethod<void>('connect', {
            'cameraId': _cameraId.text.trim(),
          });
        }
        _recorder = DoorbellRecorder();
        _subscribeToDeviceEvents();
        _recording = await _recorder!.start(
          account: _account.text,
          clientId: _clientId.text,
          cameraId: _cameraId.text,
          p2pConfig: _session?.p2pConfig ?? const P2pConfig.defaults(),
        );
        if (mounted) {
          openedLiveView = true;
          final cameraId = _cameraId.text.trim();
          final selectedDevice = _deviceFor(cameraId);
          final sessionStart = DateTime.now();
          final savedVideo = await Navigator.of(context).push<String>(
            MaterialPageRoute<String>(
              builder: (_) => LiveVideoScreen(
                recorder: _recorder!,
                cameraName: selectedDevice?.name ?? 'Front door',
                battery: selectedDevice?.battery,
                signalDbm: selectedDevice?.signalDbm,
                cameraOem: selectedDevice?.oem,
              ),
            ),
          );
          if (savedVideo != null && await File(savedVideo).length() > 0) {
            _recording = File(savedVideo);
            await _eventsStore.add(
              DoorbellEvent(
                id: DoorbellEvent.newId(),
                cameraId: cameraId,
                cameraName: selectedDevice?.name ?? 'Front door',
                type: DoorbellEventType.phone,
                startedAt: sessionStart,
                duration: DateTime.now().difference(sessionStart),
                videoPath: savedVideo,
              ),
            );
          } else {
            _recording = null;
            _error = LocaleKeys.cameras_no_video.tr();
          }
        }
      }
    } catch (error) {
      if (Platform.isAndroid && !openedLiveView) {
        try {
          await _p2pChannel.invokeMethod<void>('stop');
        } on PlatformException {
          // Keep the connection error visible when P2P cleanup also fails.
        }
      }
      _error = error.toString();
    } finally {
      if (mounted) {
        if (openedLiveView && _error == null) {
          context.pop();
        } else {
          setState(() {
            _working = false;
            _showSettings = true;
          });
        }
      }
    }
  }

  /// Stores device pushes (ring presses, motion detections) that arrive
  /// over the command socket while a capture session is active.
  void _subscribeToDeviceEvents() {
    _deviceEventSubscription ??= _recorder!.deviceEvents.listen(_onDeviceEvent);
  }

  Future<void> _onDeviceEvent(DoorbellEvent event) async {
    final device = _deviceFor(event.cameraId);
    await _eventsStore.add(event.copyWith(cameraName: device?.name ?? ''));
  }

  Future<void> _ensureSession() async {
    if (_session != null) {
      return;
    }
    _session = await AiwitApi().signIn(
      email: _account.text,
      password: _password.text,
      clientId: _clientId.text,
    );
    _devices = await AiwitApi().devices(_session!);
    if (_devices.isNotEmpty && _cameraId.text.trim().isEmpty) {
      if (!_devices.any((device) => device.cameraId == _cameraId.text)) {
        _cameraId.text = _devices.first.cameraId;
      }
      await _connectionStore.writeCameraId(_cameraId.text);
    }
  }

  AiwitDevice? _deviceFor(String cameraId) {
    for (final device in _devices) {
      if (device.cameraId == cameraId) {
        return device;
      }
    }
    return null;
  }

  Future<void> _signIn() async {
    setState(() {
      _working = true;
      _error = null;
    });
    var signedIn = false;
    try {
      _session = await AiwitApi().signIn(
        email: _account.text,
        password: _password.text,
        clientId: _clientId.text,
      );
      _devices = await AiwitApi().devices(_session!);
      if (_devices.isEmpty) {
        throw StateError('No cameras are linked to this Aiwit account.');
      }
      if (!_devices.any((device) => device.cameraId == _cameraId.text)) {
        _cameraId.text = _devices.first.cameraId;
      }
      await _connectionStore.writeCameraId(_cameraId.text);
      await _connectionStore.writeCredentials(
        email: _account.text,
        password: _password.text,
      );
      unawaited(RingNotifications.instance.syncRegistration());
      signedIn = true;
    } catch (error) {
      _error = error.toString();
    } finally {
      if (mounted) {
        setState(() => _working = false);
      }
    }
    if (signedIn && mounted) {
      await _toggle();
    }
  }

  @override
  Widget build(BuildContext context) {
    final recording = _recorder?.isRecording ?? false;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: LocaleKeys.cameras_back.tr(),
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.canPop() ? context.pop() : context.go('/'),
        ),
        title: Text(_selection?.device.name ?? 'Home Cameras'),
        actions: [
          if (_selection != null)
            IconButton(
              tooltip: LocaleKeys.cameras_settings.tr(),
              icon: const Icon(Icons.settings_outlined),
              onPressed: () {
                InjectorModule.locator<CameraSelectionStore>()
                    .requestSettings();
                context.push(doorbellRoute);
              },
            ),
          IconButton(
            tooltip: LocaleKeys.cameras_history.tr(),
            icon: const Icon(Icons.history),
            onPressed: () => context.push(doorbellEventsRoute),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          if (_selection != null && !_showSettings) ...[
            Text(
              LocaleKeys.cameras_controls.tr(),
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 18),
          ],
          if (_showSettings) ...[
            const DoorbellIntro(),
            const SizedBox(height: 20),
            TextField(
              controller: _account,
              keyboardType: TextInputType.emailAddress,
              decoration: InputDecoration(
                labelText: LocaleKeys.cameras_account_email.tr(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _password,
              obscureText: !_passwordVisible,
              enableSuggestions: false,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: LocaleKeys.cameras_password.tr(),
                suffixIcon: IconButton(
                  tooltip: _passwordVisible
                      ? LocaleKeys.cameras_hide_password.tr()
                      : LocaleKeys.cameras_show_password.tr(),
                  onPressed: () =>
                      setState(() => _passwordVisible = !_passwordVisible),
                  icon: Icon(
                    _passwordVisible ? Icons.visibility_off : Icons.visibility,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _clientId,
              readOnly: true,
              decoration: InputDecoration(
                labelText: LocaleKeys.cameras_client_id.tr(),
                helperText: LocaleKeys.cameras_client_id_help.tr(),
              ),
            ),
            const SizedBox(height: 12),
            if (_devices.isEmpty)
              Text(LocaleKeys.cameras_camera_id_help.tr())
            else
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue:
                    _devices.any((device) => device.cameraId == _cameraId.text)
                    ? _cameraId.text
                    : _devices.first.cameraId,
                decoration: InputDecoration(
                  labelText: LocaleKeys.cameras_camera.tr(),
                ),
                selectedItemBuilder: (context) => _devices
                    .map(
                      (device) => Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          device.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(growable: false),
                items: _devices
                    .map(
                      (device) => DropdownMenuItem(
                        value: device.cameraId,
                        child: Text(
                          '${device.name} (${device.cameraId})',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(growable: false),
                onChanged: (cameraId) async {
                  if (cameraId == null) {
                    return;
                  }
                  setState(() => _cameraId.text = cameraId);
                  await _connectionStore.writeCameraId(cameraId);
                },
              ),
            const SizedBox(height: 24),
            OutlinedButton(
              onPressed: _working ? null : _signIn,
              child: Text(
                _session == null
                    ? LocaleKeys.cameras_sign_in.tr()
                    : LocaleKeys.cameras_signed_in.tr(
                        args: [_session!.username],
                      ),
              ),
            ),
          ],
          if (!_showSettings) ...[
            const SizedBox(height: 12),
            if (_working)
              Center(
                child: Column(
                  children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 16),
                    Text(LocaleKeys.cameras_connecting.tr()),
                  ],
                ),
              )
            else
              FilledButton.icon(
                onPressed: Platform.isIOS ? null : _toggle,
                icon: Icon(recording ? Icons.stop : Icons.videocam),
                label: Text(
                  Platform.isIOS
                      ? LocaleKeys.cameras_ios_required.tr()
                      : LocaleKeys.cameras_start_live.tr(),
                ),
              ),
          ],
          if (Platform.isIOS) ...[
            const SizedBox(height: 8),
            Text(LocaleKeys.cameras_ios_live_help.tr()),
          ],
          if (_recording != null) ...[
            const SizedBox(height: 16),
            Text(LocaleKeys.cameras_saved_video.tr(args: [_recording!.path])),
          ],
          if (_error != null) ...[
            const SizedBox(height: 16),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
    );
  }
}
