import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:my_smart_door_bell/common/di/injector_module.dart';
import 'package:my_smart_door_bell/common/router.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/models/aiwit_device.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/models/aiwit_session.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/services/aiwit_api.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/services/p2p_client_id_store.dart';
import 'package:my_smart_door_bell/features/doorbell/history/models/doorbell_event.dart';
import 'package:my_smart_door_bell/features/doorbell/history/services/doorbell_events_store.dart';
import 'package:my_smart_door_bell/features/doorbell/home/widgets/doorbell_intro.dart';
import 'package:my_smart_door_bell/features/doorbell/live_preview/screens/live_video_screen.dart';
import 'package:my_smart_door_bell/features/doorbell/recording/models/p2p_config.dart';
import 'package:my_smart_door_bell/features/doorbell/recording/services/doorbell_recorder.dart';

class DoorbellScreen extends StatefulWidget {
  const DoorbellScreen({super.key});

  @override
  State<DoorbellScreen> createState() => _DoorbellScreenState();
}

class _DoorbellScreenState extends State<DoorbellScreen> {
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
  var _working = false;
  var _passwordVisible = false;
  StreamSubscription<DoorbellEvent>? _deviceEventSubscription;

  DoorbellEventsStore get _eventsStore =>
      InjectorModule.locator<DoorbellEventsStore>();

  @override
  void initState() {
    super.initState();
    _loadConnection();
  }

  Future<void> _loadConnection() async {
    try {
      final clientId = await _connectionStore.readOrCreate();
      final credentials = await _connectionStore.readCredentials();
      if (mounted) {
        setState(() {
          _clientId.text = clientId;
          _account.text = credentials.email;
          _password.text = credentials.password;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not create P2P client ID: $error');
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
    try {
      if (_cameraId.text.trim().isNotEmpty) {
        await _connectionStore.writeCameraId(_cameraId.text);
      }
      if (_recorder?.isRecording ?? false) {
        await _recorder!.stop();
      } else {
        await _ensureSession();
        _recorder = DoorbellRecorder();
        _subscribeToDeviceEvents();
        _recording = await _recorder!.start(
          account: _account.text,
          clientId: _clientId.text,
          cameraId: _cameraId.text,
          p2pConfig: _session?.p2pConfig ?? const P2pConfig.defaults(),
        );
        if (mounted) {
          final cameraId = _cameraId.text.trim();
          final selectedDevice = _deviceFor(cameraId);
          final sessionStart = DateTime.now();
          final savedVideo = await Navigator.of(context).push<String>(
            MaterialPageRoute<String>(
              builder: (_) => LiveVideoScreen(
                recorder: _recorder!,
                cameraName: selectedDevice?.name ?? 'Front door',
                batteryPercent: selectedDevice?.batteryPercent,
                signalDbm: selectedDevice?.signalDbm,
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
            _error = 'The camera sent no playable video during this capture.';
          }
        }
      }
    } catch (error) {
      _error = error.toString();
    } finally {
      if (mounted) {
        setState(() => _working = false);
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
    await _connectionStore.writeCredentials(
      email: _account.text,
      password: _password.text,
    );
    _session = await AiwitApi().signIn(
      email: _account.text,
      password: _password.text,
      clientId: _clientId.text,
    );
    _devices = await AiwitApi().devices(_session!);
    if (_devices.isNotEmpty && _cameraId.text.trim().isEmpty) {
      _cameraId.text = _devices.first.cameraId;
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
    try {
      await _connectionStore.writeCredentials(
        email: _account.text,
        password: _password.text,
      );
      _session = await AiwitApi().signIn(
        email: _account.text,
        password: _password.text,
        clientId: _clientId.text,
      );
      _devices = await AiwitApi().devices(_session!);
      if (_devices.isEmpty) {
        throw StateError('No cameras are linked to this Aiwit account.');
      }
      _cameraId.text = _devices.first.cameraId;
      await _connectionStore.writeCameraId(_cameraId.text);
    } catch (error) {
      _error = error.toString();
    } finally {
      if (mounted) {
        setState(() => _working = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final recording = _recorder?.isRecording ?? false;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.go('/'),
        ),
        title: const Text('MySmartDoorBell'),
        actions: [
          IconButton(
            tooltip: 'Event history',
            icon: const Icon(Icons.history),
            onPressed: () => context.push(doorbellEventsRoute),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const DoorbellIntro(),
          const SizedBox(height: 20),
          TextField(
            controller: _account,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'Account email'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _password,
            obscureText: !_passwordVisible,
            enableSuggestions: false,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: 'Aiwit password',
              suffixIcon: IconButton(
                tooltip: _passwordVisible ? 'Hide password' : 'Show password',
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
            decoration: const InputDecoration(
              labelText: 'P2P client ID',
              helperText: 'Generated automatically for this phone',
            ),
          ),
          const SizedBox(height: 12),
          if (_devices.isEmpty)
            const Text(
              'Camera ID will be selected automatically after successful sign-in.',
            )
          else
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue:
                  _devices.any((device) => device.cameraId == _cameraId.text)
                  ? _cameraId.text
                  : _devices.first.cameraId,
              decoration: const InputDecoration(labelText: 'Camera'),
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
                  ? 'Sign in to Aiwit'
                  : 'Signed in as ${_session!.username}',
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _working || _session == null || Platform.isIOS
                ? null
                : _toggle,
            icon: Icon(recording ? Icons.stop : Icons.videocam),
            label: Text(
              _working
                  ? 'Working…'
                  : recording
                  ? 'Stop live capture'
                  : _session == null
                  ? 'Sign in to load camera'
                  : Platform.isIOS
                  ? 'iOS P2P SDK required'
                  : 'Start live capture',
            ),
          ),
          if (Platform.isIOS) ...[
            const SizedBox(height: 8),
            const Text(
              'Live P2P capture requires the camera vendor’s iOS VCTP2P SDK. '
              'The current project includes only the Android library.',
            ),
          ],
          if (_recording != null) ...[
            const SizedBox(height: 16),
            Text('Saved video: ${_recording!.path}'),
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
