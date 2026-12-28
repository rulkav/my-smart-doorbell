import 'dart:async';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/models/aiwit_battery.dart';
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
    super.key,
  });
  final DoorbellRecorder recorder;
  final String cameraName;
  final AiwitBattery? battery;
  final int? signalDbm;

  @override
  State<LiveVideoScreen> createState() => _LiveVideoScreenState();
}

class _LiveVideoScreenState extends State<LiveVideoScreen> {
  static const _channel = MethodChannel('smart_doorbell/live_video');
  Timer? _statsTimer;
  Timer? _wakelockTimer;
  bool _isClosing = false;
  bool _streamStopped = false;
  bool _cameraAudioBlocked = false;
  bool _talkEnabled = false;
  bool _talkTransition = false;
  bool _showInlineVideo = true;
  String? _savedRecordingPath;
  int _downKbps = 0;
  int _upKbps = 0;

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
          await _channel.invokeMethod<void>('startRecording', {
            'path': recordingPath,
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
        });
        await _channel.invokeMethod<void>('setAudioBlocked', {
          'blocked': _cameraAudioBlocked,
        });
      } on PlatformException {
        // The platform view can be recreated while moving between routes.
      }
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
      if (mounted) {
        setState(() {
          if (downKbps is num) {
            _downKbps = downKbps.round();
          }
          if (upKbps is num) {
            _upKbps = upKbps.round();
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
    _wakelockTimer?.cancel();
    unawaited(WakelockPlus.disable());
    unawaited(_stopStream());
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
    final blocked = !_cameraAudioBlocked;
    setState(() => _cameraAudioBlocked = blocked);
    try {
      await _channel.invokeMethod<void>('setAudioBlocked', {
        'blocked': blocked || _talkEnabled,
      });
    } on PlatformException {
      if (mounted) {
        setState(() => _cameraAudioBlocked = !blocked);
      }
    }
  }

  Future<void> _openFullscreen() async {
    if (!mounted) {
      return;
    }
    await _stopTalk();
    setState(() => _showInlineVideo = false);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) {
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _LiveVideoFullscreenScreen(recorder: widget.recorder),
      ),
    );
    if (!mounted) {
      return;
    }
    setState(() => _showInlineVideo = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_configureVideo());
      }
    });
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
    try {
      if (Platform.isAndroid) {
        await _channel.invokeMethod<void>('setAudioBlocked', {
          'blocked': _cameraAudioBlocked,
        });
      }
    } on PlatformException {
      // The relay may have already stopped.
    }
    if (mounted) {
      setState(() => _talkEnabled = false);
    }
  }

  Future<void> _toggleTalk() async {
    if (_talkTransition) {
      return;
    }
    _talkTransition = true;
    try {
      if (_talkEnabled) {
        await _stopTalk();
      } else {
        await _channel.invokeMethod<void>('ensureAudioPermission');
        await widget.recorder.startTalk();
        await _channel.invokeMethod<void>('setAudioBlocked', {'blocked': true});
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

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, result) {
      if (didPop) {
        return;
      }
      unawaited(_close());
    },
    child: Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxHeight < 760;
            return SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              child: Column(
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(16, compact ? 10 : 16, 16, 0),
                    child: LiveHeader(
                      cameraName: widget.cameraName,
                      battery: widget.battery,
                      signalDbm: widget.signalDbm,
                      downKbps: _downKbps,
                      upKbps: _upKbps,
                      onBack: _isClosing ? null : _close,
                      compact: compact,
                    ),
                  ),
                  SizedBox(height: compact ? 12 : 28),
                  AspectRatio(
                    aspectRatio: 16 / 9,
                    child: _showInlineVideo
                        ? const AndroidView(
                            viewType: 'smart_doorbell/live_video',
                          )
                        : const ColoredBox(color: Colors.black),
                  ),
                  SizedBox(height: compact ? 16 : 28),
                  Padding(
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
                ],
              ),
            );
          },
        ),
      ),
    ),
  );
}

class _LiveVideoFullscreenScreen extends StatefulWidget {
  const _LiveVideoFullscreenScreen({required this.recorder});

  final DoorbellRecorder recorder;

  @override
  State<_LiveVideoFullscreenScreen> createState() =>
      _LiveVideoFullscreenScreenState();
}

class _LiveVideoFullscreenScreenState
    extends State<_LiveVideoFullscreenScreen> {
  static const _channel = MethodChannel('smart_doorbell/live_video');
  late final Future<void> _orientationReady;
  var _closing = false;

  @override
  void initState() {
    super.initState();
    _orientationReady = _enterFullscreen();
    unawaited(_configureVideo());
  }

  Future<void> _enterFullscreen() async {
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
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
        await _channel.invokeMethod<void>('configure', {
          'key': key,
          'relayHost': relayHost,
          'videoPort': videoPort,
          'audioPort': audioPort,
          'speakPort': speakPort,
          'useKcp': widget.recorder.useKcp,
          'clientId': clientId,
          'cameraId': cameraId,
        });
      } on PlatformException {
        // Fullscreen should remain dismissible even if video setup is delayed.
      }
    }
  }

  Future<void> _exit() async {
    if (_closing) {
      return;
    }
    _closing = true;
    await _orientationReady;
    await _leaveFullscreen();
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _leaveFullscreen() async {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  }

  @override
  void dispose() {
    unawaited(_leaveFullscreen());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, result) {
      if (!didPop) {
        unawaited(_exit());
      }
    },
    child: Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          const Positioned.fill(
            child: AndroidView(viewType: 'smart_doorbell/live_video'),
          ),
          Positioned(
            left: 16,
            top: 16,
            child: SafeArea(
              child: LiveCircleButton(
                icon: Icons.arrow_back_ios_new,
                onPressed: _exit,
                color: const Color(0xff3f63f1),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
