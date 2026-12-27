import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'doorbell_recorder.dart';

class LiveVideoScreen extends StatefulWidget {
  const LiveVideoScreen({
    required this.recorder,
    required this.cameraName,
    this.batteryPercent,
    this.signalDbm,
    super.key,
  });
  final DoorbellRecorder recorder;
  final String cameraName;
  final int? batteryPercent;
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
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(path ?? 'Screenshot saved.')));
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
        'blocked': blocked,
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

  void _toggleTalk() {
    setState(() => _talkEnabled = !_talkEnabled);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _talkEnabled
              ? 'Talk-back audio path is not wired yet.'
              : 'Talk-back disabled.',
        ),
      ),
    );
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
                    child: _LiveHeader(
                      cameraName: widget.cameraName,
                      batteryPercent: widget.batteryPercent,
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
                    child: _LiveControls(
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
  var _closing = false;

  @override
  void initState() {
    super.initState();
    unawaited(_enterFullscreen());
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
    await _leaveFullscreen();
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _leaveFullscreen() async {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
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
              child: _CircleButton(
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

class _LiveHeader extends StatelessWidget {
  const _LiveHeader({
    required this.cameraName,
    required this.batteryPercent,
    required this.signalDbm,
    required this.downKbps,
    required this.upKbps,
    required this.onBack,
    required this.compact,
  });

  final String cameraName;
  final int? batteryPercent;
  final int? signalDbm;
  final int downKbps;
  final int upKbps;
  final VoidCallback? onBack;
  final bool compact;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Row(
        children: [
          _CircleButton(
            icon: Icons.arrow_back_ios_new,
            onPressed: onBack,
            color: const Color(0xff3f63f1),
          ),
          Expanded(
            child: Text(
              cameraName,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white,
                fontSize: compact ? 22 : 26,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 52),
        ],
      ),
      SizedBox(height: compact ? 14 : 24),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.circle,
                      color: Color(0xff29c951),
                      size: 22,
                    ),
                    const SizedBox(width: 14),
                    const Icon(Icons.wifi, color: Colors.white, size: 28),
                    const SizedBox(width: 6),
                    Text(
                      signalDbm == null ? '--dBm' : '${signalDbm}dBm',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: compact ? 17 : 20,
                      ),
                    ),
                  ],
                ),
                SizedBox(height: compact ? 4 : 8),
                Wrap(
                  spacing: 8,
                  children: [
                    Text(
                      '${upKbps}KB/S↑',
                      style: TextStyle(
                        color: Color(0xff3867ff),
                        fontSize: compact ? 17 : 20,
                      ),
                    ),
                    Text(
                      '↓ ${downKbps}KB/S',
                      style: TextStyle(
                        color: Color(0xff38d765),
                        fontSize: compact ? 17 : 20,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.battery_5_bar,
                    color: Colors.white,
                    size: 30,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    batteryPercent == null ? '--%' : '$batteryPercent%',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: compact ? 17 : 20,
                    ),
                  ),
                ],
              ),
              SizedBox(height: compact ? 8 : 12),
              const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _OutlinedBadge(text: 'FHD'),
                  SizedBox(width: 12),
                  Icon(Icons.videocam, color: Colors.white, size: 30),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );
}

class _LiveControls extends StatelessWidget {
  const _LiveControls({
    required this.cameraAudioBlocked,
    required this.talkEnabled,
    required this.compact,
    required this.onScreenshot,
    required this.onAudioBlock,
    required this.onFullscreen,
    required this.onTalk,
  });

  final bool cameraAudioBlocked;
  final bool talkEnabled;
  final bool compact;
  final VoidCallback onScreenshot;
  final VoidCallback onAudioBlock;
  final VoidCallback onFullscreen;
  final VoidCallback onTalk;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          Expanded(
            child: _ActionButton(
              icon: Icons.add_photo_alternate_outlined,
              label: 'Screenshot',
              compact: compact,
              onPressed: onScreenshot,
            ),
          ),
          Expanded(
            child: _ActionButton(
              icon: cameraAudioBlocked ? Icons.volume_off : Icons.volume_up,
              label: 'Camera audio',
              compact: compact,
              selected: cameraAudioBlocked,
              onPressed: onAudioBlock,
            ),
          ),
          Expanded(
            child: _ActionButton(
              icon: Icons.fullscreen,
              label: 'Fullscreen',
              compact: compact,
              onPressed: onFullscreen,
            ),
          ),
        ],
      ),
      SizedBox(height: compact ? 24 : 56),
      GestureDetector(
        onTap: onTalk,
        child: Container(
          width: compact ? 96 : 124,
          height: compact ? 96 : 124,
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            color: Color(0xff69717a),
          ),
          child: Icon(
            talkEnabled ? Icons.mic : Icons.mic_none,
            color: talkEnabled ? const Color(0xff38d765) : Colors.white,
            size: compact ? 54 : 70,
          ),
        ),
      ),
    ],
  );
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.compact,
    required this.onPressed,
    this.selected = false,
  });

  final IconData icon;
  final String label;
  final bool compact;
  final VoidCallback onPressed;
  final bool selected;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      _CircleButton(
        icon: icon,
        onPressed: onPressed,
        size: compact ? 74 : 92,
        iconSize: compact ? 38 : 48,
        color: selected ? const Color(0xff3f63f1) : const Color(0xff3a3a40),
      ),
      SizedBox(height: compact ? 8 : 14),
      Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: TextStyle(color: Colors.white, fontSize: compact ? 16 : 20),
      ),
    ],
  );
}

class _CircleButton extends StatelessWidget {
  const _CircleButton({
    required this.icon,
    required this.onPressed,
    required this.color,
    this.size = 52,
    this.iconSize = 30,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final Color color;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: size,
    height: size,
    child: IconButton.filled(
      style: IconButton.styleFrom(backgroundColor: color),
      onPressed: onPressed,
      icon: Icon(icon, color: Colors.white, size: iconSize),
    ),
  );
}

class _OutlinedBadge extends StatelessWidget {
  const _OutlinedBadge({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border.all(color: Colors.white, width: 2),
      borderRadius: BorderRadius.circular(3),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      child: Text(
        text,
        style: const TextStyle(color: Colors.white, fontSize: 17, height: 1),
      ),
    ),
  );
}
