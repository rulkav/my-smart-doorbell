import 'dart:async';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/models/aiwit_battery.dart';
import 'package:my_smart_door_bell/features/doorbell/history/services/local_receiver_client.dart';
import 'package:my_smart_door_bell/features/doorbell/live_preview/widgets/live_video_widgets.dart';
import 'package:my_smart_door_bell/features/doorbell/recording/services/doorbell_recorder.dart';
import 'package:my_smart_door_bell/generated/locale_keys.g.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

class LiveVideoScreen extends StatefulWidget {
  const LiveVideoScreen({
    required this.recorder,
    required this.cameraName,
    this.battery,
    this.signalDbm,
    this.cameraOem,
    super.key,
  });
  final DoorbellRecorder recorder;
  final String cameraName;
  final AiwitBattery? battery;
  final int? signalDbm;
  final String? cameraOem;

  @override
  State<LiveVideoScreen> createState() => _LiveVideoScreenState();
}

class _LiveVideoScreenState extends State<LiveVideoScreen> {
  static const _channel = MethodChannel('smart_doorbell/live_video');
  static const _p2pChannel = MethodChannel('smart_doorbell/p2p');
  Timer? _statsTimer;
  Timer? _wakeupTimer;
  Timer? _wakelockTimer;
  bool _isClosing = false;
  bool _streamStopped = false;
  bool _cameraAudioBlocked = false;
  bool _audioTransition = false;
  bool _talkEnabled = false;
  bool _talkTransition = false;
  bool _fullscreen = false;
  bool _fullscreenTransition = false;
  bool _showFullscreenControls = false;
  double _zoom = 1;
  double _zoomAtGestureStart = 1;
  Offset _pan = Offset.zero;
  String? _savedRecordingPath;
  int _downKbps = 0;
  int _upKbps = 0;
  int _videoAgeMs = -1;
  bool _waking = false;

  @override
  void initState() {
    super.initState();
    unawaited(WakelockPlus.enable());
    _wakelockTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      unawaited(WakelockPlus.enable());
    });
    _statsTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      unawaited(_refreshStats());
    });
    unawaited(_configureVideo());
  }

  Future<void> _configureVideo() async {
    final key = widget.recorder.previewKey;
    final relayHost = widget.recorder.relayHost;
    final videoPort = widget.recorder.videoPort;
    final audioPort = widget.recorder.audioPort;
    final speakPort = widget.recorder.speakPort;
    final clientId = widget.recorder.clientId;
    final cameraId = widget.recorder.cameraId;
    if (Platform.isAndroid &&
        key != null &&
        relayHost != null &&
        videoPort != null &&
        audioPort != null &&
        speakPort != null &&
        clientId != null &&
        cameraId != null) {
      try {
        final recordingPath = widget.recorder.recordingPath;
        if (recordingPath != null) {
          final receiver = LocalReceiverClient();
          var recordAudio = (await receiver.cachedHistorySettings(cameraId))
              .recordAudio;
          try {
            final settings = await receiver.settings(cameraId: cameraId);
            if (settings.isConfigured) {
              recordAudio =
                  (await receiver
                          .historySettings(settings)
                          .timeout(const Duration(seconds: 2)))
                      .recordAudio;
            }
          } catch (_) {
            // A local capture can continue when the receiver is offline.
          }
          await _channel.invokeMethod<void>('startRecording', {
            'path': recordingPath,
            'recordAudio': recordAudio,
          });
        }
        await _channel.invokeMethod<void>('configure', {
          'key': key,
          'relayHost': relayHost,
          'videoPort': videoPort,
          'audioPort': audioPort,
          'speakPort': speakPort,
          'useKcp': widget.recorder.useKcp,
          'clientId': clientId,
          'cameraId': cameraId,
          'cameraOem': widget.cameraOem,
        });
        await _channel.invokeMethod<void>('setAudioBlocked', {
          'blocked': _cameraAudioBlocked,
        });
        _wakeupTimer?.cancel();
        _wakeupTimer = Timer.periodic(const Duration(seconds: 3), (_) {
          unawaited(_retryWakeup());
        });
      } on PlatformException {
        // The platform view can be recreated while moving between routes.
      }
    }
  }

  Future<void> _retryWakeup() async {
    if (_streamStopped || (_videoAgeMs >= 0 && _videoAgeMs < 5000) || _waking) {
      return;
    }
    _waking = true;
    try {
      await widget.recorder.retryWakeup();
      final key = widget.recorder.previewKey;
      final host = widget.recorder.relayHost;
      final videoPort = widget.recorder.videoPort;
      if (key != null && host != null && videoPort != null) {
        await _channel.invokeMethod<void>('configure', {
          'key': key,
          'relayHost': host,
          'videoPort': videoPort,
          'audioPort': widget.recorder.audioPort ?? 0,
          'speakPort': widget.recorder.speakPort ?? 0,
          'useKcp': widget.recorder.useKcp,
          'clientId': widget.recorder.clientId,
          'cameraId': widget.recorder.cameraId,
          'cameraOem': widget.cameraOem,
        });
      }
    } on Object {
      // A later wakeup can still succeed while the camera is waking.
    } finally {
      _waking = false;
    }
  }

  Future<void> _refreshStats() async {
    if (!mounted || !Platform.isAndroid) {
      return;
    }
    try {
      final stats = await _channel.invokeMapMethod<String, Object?>('stats');
      final downKbps = stats?['downKbps'];
      final upKbps = stats?['upKbps'];
      final videoAgeMs = stats?['videoAgeMs'];
      if (mounted) {
        setState(() {
          if (downKbps is num) {
            _downKbps = downKbps.round();
          }
          if (upKbps is num) {
            _upKbps = upKbps.round();
          }
          if (videoAgeMs is num) {
            _videoAgeMs = videoAgeMs.round();
          }
        });
      }
    } on PlatformException {
      // Stats are informational; video playback should not depend on them.
    }
  }

  Future<void> _stopStream() async {
    if (_streamStopped) {
      return;
    }
    _streamStopped = true;
    _wakeupTimer?.cancel();

    if (Platform.isAndroid) {
      try {
        await _p2pChannel.invokeMethod<void>('stop');
      } on PlatformException {
        // The command session must still close when P2P is unavailable.
      }
    }

    await _stopTalk();

    try {
      if (Platform.isAndroid) {
        _savedRecordingPath = await _channel.invokeMethod<String>(
          'stopRecording',
        );
        await _channel.invokeMethod<void>('stop');
      }
    } on PlatformException {
      // The route should still close and the command session should still end.
    }

    try {
      await widget.recorder.stop();
    } on Object {
      // Stop is best-effort during route teardown.
    }
  }

  Future<void> _close() async {
    if (_isClosing) {
      return;
    }
    _isClosing = true;

    await _stopStream();
    if (mounted) {
      Navigator.of(context).pop(_savedRecordingPath);
    }
  }

  @override
  void dispose() {
    _statsTimer?.cancel();
    _wakeupTimer?.cancel();
    _wakelockTimer?.cancel();
    unawaited(WakelockPlus.disable());
    unawaited(_stopStream());
    if (_fullscreen) {
      unawaited(
        SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]),
      );
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    super.dispose();
  }

  Future<void> _takeScreenshot() async {
    try {
      final path = await _channel.invokeMethod<String>('screenshot');
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(path ?? 'Screenshot saved.')));
    } on PlatformException catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Screenshot failed: ${error.message}')),
      );
    }
  }

  Future<void> _toggleCameraAudio() async {
    if (_audioTransition || _streamStopped) {
      return;
    }
    _audioTransition = true;
    final blocked = !_cameraAudioBlocked;
    try {
      await _channel.invokeMethod<void>('setAudioBlocked', {
        'blocked': blocked,
      });
      if (mounted) {
        setState(() => _cameraAudioBlocked = blocked);
      }
    } on PlatformException {
      // Keep the last confirmed state when the native view is unavailable.
    } finally {
      _audioTransition = false;
    }
  }

  Future<void> _openFullscreen() async {
    if (!mounted || _fullscreen || _fullscreenTransition) {
      return;
    }
    _fullscreenTransition = true;
    setState(() => _fullscreen = true);
    try {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } finally {
      _fullscreenTransition = false;
    }
  }

  Future<void> _leaveFullscreen() async {
    if (!_fullscreen || _fullscreenTransition) {
      return;
    }
    _fullscreenTransition = true;
    try {
      try {
        await _channel.invokeMethod<void>('setZoom', {
          'scale': 1.0,
          'panX': 0.0,
          'panY': 0.0,
        });
      } on PlatformException {
        // Orientation must still recover if the video view has detached.
      }
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      if (mounted) {
        setState(() {
          _fullscreen = false;
          _showFullscreenControls = false;
          _zoom = 1;
          _pan = Offset.zero;
        });
      }
    } finally {
      _fullscreenTransition = false;
    }
  }

  void _updateZoom(ScaleUpdateDetails details) {
    final nextZoom = (_zoomAtGestureStart * details.scale).clamp(1.0, 5.0);
    if (nextZoom == 1) {
      _pan = Offset.zero;
    } else {
      _pan += details.focalPointDelta;
    }
    _zoom = nextZoom;
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    unawaited(_applyZoom(pixelRatio));
  }

  Future<void> _applyZoom(double pixelRatio) async {
    try {
      await _channel.invokeMethod<void>('setZoom', {
        'scale': _zoom,
        'panX': _pan.dx * pixelRatio,
        'panY': _pan.dy * pixelRatio,
      });
    } on PlatformException {
      // Zoom is only available while the Android video view is attached.
    }
  }

  Future<void> _stopTalk() async {
    if (!_talkEnabled && !widget.recorder.isTalking) {
      return;
    }
    try {
      if (Platform.isAndroid) {
        await _channel.invokeMethod<void>('stopTalk');
      }
    } on PlatformException {
      // The view may have been disposed during a route transition.
    }
    try {
      await widget.recorder.stopTalk();
    } on Object {
      // The preview can still close when the command connection is gone.
    }
    if (mounted) {
      setState(() => _talkEnabled = false);
    }
  }

  Future<void> _toggleTalk() async {
    if (_talkTransition || _streamStopped) {
      return;
    }
    _talkTransition = true;
    try {
      if (_talkEnabled) {
        await _stopTalk();
      } else {
        await _channel.invokeMethod<void>('ensureAudioPermission');
        await widget.recorder.startTalk();
        await _channel.invokeMethod<void>('startTalk');
        if (mounted) {
          setState(() => _talkEnabled = true);
        }
      }
    } on Object catch (error) {
      await _stopTalk();
      if (mounted) {
        final message =
            error is PlatformException && error.code == 'MICROPHONE_DENIED'
            ? LocaleKeys.cameras_microphone_denied.tr()
            : LocaleKeys.cameras_talkback_failed.tr();
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      _talkTransition = false;
    }
  }

  Widget _fullscreenControls() => Positioned(
    left: 0,
    right: 0,
    bottom: 0,
    child: IgnorePointer(
      ignoring: !_showFullscreenControls,
      child: AnimatedOpacity(
        opacity: _showFullscreenControls ? 1 : 0,
        duration: const Duration(milliseconds: 180),
        child: ColoredBox(
          color: const Color(0xcc000000),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 18),
            child: Row(
              children: [
                Expanded(
                  child: LiveActionButton(
                    icon: Icons.add_photo_alternate_outlined,
                    label: LocaleKeys.cameras_screenshot.tr(),
                    compact: true,
                    onPressed: _takeScreenshot,
                  ),
                ),
                Expanded(
                  child: LiveActionButton(
                    icon: _cameraAudioBlocked
                        ? Icons.volume_off
                        : Icons.volume_up,
                    label: LocaleKeys.cameras_camera_audio.tr(),
                    compact: true,
                    selected: !_cameraAudioBlocked,
                    onPressed: _toggleCameraAudio,
                  ),
                ),
                Expanded(
                  child: LiveActionButton(
                    icon: Icons.fullscreen_exit,
                    label: LocaleKeys.cameras_fullscreen_exit.tr(),
                    compact: true,
                    onPressed: _leaveFullscreen,
                  ),
                ),
                Expanded(
                  child: LiveActionButton(
                    icon: _talkEnabled ? Icons.mic : Icons.mic_none,
                    label: LocaleKeys.cameras_microphone.tr(),
                    compact: true,
                    selected: _talkEnabled,
                    onPressed: _toggleTalk,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, result) {
      if (didPop) {
        return;
      }
      if (_fullscreen) {
        unawaited(_leaveFullscreen());
      } else {
        unawaited(_close());
      }
    },
    child: Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        top: !_fullscreen,
        bottom: !_fullscreen,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxHeight < 760;
            final videoHeight = _fullscreen
                ? constraints.maxHeight
                : constraints.maxWidth * 9 / 16;
            return Stack(
              children: [
                SingleChildScrollView(
                  physics: _fullscreen
                      ? const NeverScrollableScrollPhysics()
                      : const ClampingScrollPhysics(),
                  child: Column(
                    children: [
                      Offstage(
                        offstage: _fullscreen,
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            16,
                            compact ? 10 : 16,
                            16,
                            0,
                          ),
                          child: LiveHeader(
                            cameraName: widget.cameraName,
                            battery: widget.battery,
                            signalDbm: widget.signalDbm,
                            downKbps: _downKbps,
                            upKbps: _upKbps,
                            hasVideo: _videoAgeMs >= 0 && _videoAgeMs < 5000,
                            onBack: _isClosing ? null : _close,
                            compact: compact,
                          ),
                        ),
                      ),
                      Offstage(
                        offstage: _fullscreen,
                        child: SizedBox(height: compact ? 12 : 28),
                      ),
                      SizedBox(
                        width: constraints.maxWidth,
                        height: videoHeight,
                        child: Stack(
                          children: [
                            const Positioned.fill(
                              child: AndroidView(
                                viewType: 'smart_doorbell/live_video',
                              ),
                            ),
                            Positioned.fill(
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: _fullscreen
                                    ? () => setState(
                                        () => _showFullscreenControls =
                                            !_showFullscreenControls,
                                      )
                                    : null,
                                onScaleStart: (_) =>
                                    _zoomAtGestureStart = _zoom,
                                onScaleUpdate: _updateZoom,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Offstage(
                        offstage: _fullscreen,
                        child: SizedBox(height: compact ? 16 : 28),
                      ),
                      Offstage(
                        offstage: _fullscreen,
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: LiveControls(
                            cameraAudioBlocked: _cameraAudioBlocked,
                            talkEnabled: _talkEnabled,
                            compact: compact,
                            onScreenshot: _takeScreenshot,
                            onAudioBlock: _toggleCameraAudio,
                            onFullscreen: _openFullscreen,
                            onTalk: _toggleTalk,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (_fullscreen) _fullscreenControls(),
              ],
            );
          },
        ),
      ),
    ),
  );
}
