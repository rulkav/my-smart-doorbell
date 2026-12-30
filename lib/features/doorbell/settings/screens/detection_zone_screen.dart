import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/services/p2p_client_id_store.dart';
import 'package:my_smart_door_bell/features/doorbell/recording/services/doorbell_recorder.dart';
import 'package:my_smart_door_bell/features/doorbell/settings/models/detection_zone.dart';
import 'package:my_smart_door_bell/features/doorbell/settings/services/camera_settings_selection_store.dart';
import 'package:my_smart_door_bell/features/doorbell/settings/services/doorbell_device_settings_service.dart';

class DetectionZoneScreen extends StatefulWidget {
  const DetectionZoneScreen({required this.selection, super.key});

  final CameraSettingsSelection selection;

  @override
  State<DetectionZoneScreen> createState() => _DetectionZoneScreenState();
}

class _DetectionZoneScreenState extends State<DetectionZoneScreen>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('smart_doorbell/live_video');
  final _service = DoorbellDeviceSettingsService();
  final _connectionStore = P2pClientIdStore();
  DoorbellRecorder? _recorder;
  Timer? _videoPoll;
  DetectionZone? _zone;
  DetectionZone? _confirmedZone;
  String? _error;
  String? _videoError;
  bool _loading = true;
  bool _saving = false;
  bool _videoReady = false;
  bool _eraser = false;
  int? _lastCell;
  int _videoPollCount = 0;
  int _viewGeneration = 0;
  bool _pollingVideo = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]),
    );
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _videoPoll?.cancel();
    unawaited(_stopPreview());
    unawaited(
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
      ]),
    );
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    final view = WidgetsBinding.instance.platformDispatcher.views.firstOrNull;
    if (view == null) {
      return;
    }
    final landscape = view.physicalSize.width > view.physicalSize.height;
    unawaited(
      SystemChrome.setEnabledSystemUIMode(
        landscape ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      ),
    );
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final selection = widget.selection;
      final zone = await _service.loadZone(
        selection.session,
        selection.device.cameraId,
      );
      if (mounted) {
        setState(() {
          _zone = zone;
          _confirmedZone = zone;
        });
      }
      if (_recorder == null && Platform.isAndroid) {
        await _startPreview();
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

  Future<void> _startPreview() async {
    _videoError = null;
    if (mounted) {
      setState(() => _viewGeneration++);
    }
    final credentials = await _connectionStore.readCredentials();
    if (credentials.email.isEmpty) {
      throw StateError('Camera account is not connected.');
    }
    final selection = widget.selection;
    final recorder = DoorbellRecorder();
    _recorder = recorder;
    try {
      await recorder.start(
        account: credentials.email,
        clientId: selection.session.clientId,
        cameraId: selection.device.cameraId,
        p2pConfig: selection.session.p2pConfig,
      );
      await _channel.invokeMethod<void>('configure', {
        'key': recorder.previewKey,
        'relayHost': recorder.relayHost,
        'videoPort': recorder.videoPort,
        'audioPort': recorder.audioPort,
        'speakPort': recorder.speakPort,
        'useKcp': recorder.useKcp,
        'clientId': recorder.clientId,
        'cameraId': recorder.cameraId,
        'cameraOem': selection.device.oem,
      });
      await _channel.invokeMethod<void>('setAudioBlocked', {'blocked': true});
      _videoPollCount = 0;
      _videoPoll = Timer.periodic(const Duration(milliseconds: 500), (_) {
        unawaited(_checkVideoFrame());
      });
    } catch (error) {
      await _stopPreview();
      if (mounted) {
        setState(() => _videoError = error.toString());
      }
    }
  }

  Future<void> _checkVideoFrame() async {
    if (!mounted || _pollingVideo || _videoReady) {
      return;
    }
    _pollingVideo = true;
    try {
      final stats = await _channel.invokeMapMethod<String, Object?>('stats');
      final bytes = stats?['receivedBytes'];
      if (bytes is num && bytes > 0 && mounted) {
        _videoPoll?.cancel();
        setState(() => _videoReady = true);
      } else if (++_videoPollCount >= 60 && mounted) {
        _videoPoll?.cancel();
        setState(() => _videoError = 'No image received from camera.');
      }
    } on PlatformException {
      if (++_videoPollCount >= 60 && mounted) {
        _videoPoll?.cancel();
        setState(() => _videoError = 'Camera video is unavailable.');
      }
    } finally {
      _pollingVideo = false;
    }
  }

  Future<void> _stopPreview() async {
    _videoPoll?.cancel();
    final recorder = _recorder;
    _recorder = null;
    if (recorder == null) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('stop');
    } on PlatformException {
      // Still release the command socket if the platform view has gone away.
    }
    try {
      await recorder.stop();
    } catch (_) {
      // The route is closing; the device connection may already be gone.
    }
  }

  void _paintCell(Offset position, Size size) {
    final zone = _zone;
    if (zone == null || !_videoReady || _saving) {
      return;
    }
    final column = (position.dx * DetectionZone.width / size.width).floor();
    final row = (position.dy * DetectionZone.height / size.height).floor();
    if (column < 0 ||
        column >= DetectionZone.width ||
        row < 0 ||
        row >= DetectionZone.height) {
      return;
    }
    final index = row * DetectionZone.width + column;
    if (index == _lastCell) {
      return;
    }
    _lastCell = index;
    setState(() => _zone = zone.withCell(index, !_eraser));
  }

  void _replaceCells(bool Function(bool) transform) {
    final zone = _zone;
    if (zone == null) {
      return;
    }
    setState(
      () => _zone = zone.copyWith(
        cells: zone.cells.map(transform).toList(growable: false),
      ),
    );
  }

  Future<void> _save() async {
    final zone = _zone;
    if (zone == null || !_videoReady || _saving) {
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    var saved = false;
    try {
      // The recorder owns a command socket with this same client ID. Release
      // it before the settings service opens its own command session.
      await _stopPreview();
      if (mounted) {
        setState(() => _videoReady = false);
      }
      final selection = widget.selection;
      final confirmed = await _service.saveZone(
        selection.session,
        selection.device.cameraId,
        zone,
      );
      if (mounted) {
        setState(() {
          _zone = confirmed;
          _confirmedZone = confirmed;
        });
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Detection zones saved.')));
        saved = true;
      }
    } catch (error) {
      try {
        final selection = widget.selection;
        final actual = await _service.loadZone(
          selection.session,
          selection.device.cameraId,
        );
        _confirmedZone = actual;
      } catch (_) {}
      if (mounted) {
        setState(() {
          _zone = _confirmedZone;
          _error = error.toString();
        });
      }
    } finally {
      if (mounted) {
        if (!saved && Platform.isAndroid) {
          await _startPreview();
        }
        if (mounted) {
          setState(() => _saving = false);
          if (saved) {
            Navigator.of(context).pop();
          }
        }
      }
    }
  }

  Widget _preview() => LayoutBuilder(
    builder: (context, constraints) {
      final size = Size(constraints.maxWidth, constraints.maxHeight);
      return Stack(
        children: [
          if (Platform.isAndroid)
            Positioned.fill(
              child: AndroidView(
                key: ValueKey(_viewGeneration),
                viewType: 'smart_doorbell/live_video',
              ),
            )
          else
            const Positioned.fill(child: ColoredBox(color: Colors.black)),
          if (!_videoReady)
            Center(
              child: Text(
                _videoError ?? 'Connecting to camera image…',
                style: const TextStyle(color: Colors.white),
              ),
            ),
          if (_videoReady) ...[
            Positioned.fill(
              child: CustomPaint(painter: _ZonePainter(_zone!.cells)),
            ),
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (details) {
                  _lastCell = null;
                  _paintCell(details.localPosition, size);
                },
                onPanUpdate: (details) =>
                    _paintCell(details.localPosition, size),
                onPanEnd: (_) => _lastCell = null,
                onTapDown: (details) {
                  _lastCell = null;
                  _paintCell(details.localPosition, size);
                },
              ),
            ),
          ],
        ],
      );
    },
  );

  Widget _actions() => Wrap(
    alignment: WrapAlignment.center,
    spacing: 8,
    children: [
      OutlinedButton(
        onPressed: _videoReady && !_saving
            ? () => _replaceCells((_) => false)
            : null,
        child: const Text('Delete'),
      ),
      OutlinedButton(
        onPressed: _videoReady && !_saving
            ? () => _replaceCells((cell) => !cell)
            : null,
        child: const Text('Reverse'),
      ),
      FilterChip(
        label: const Text('Eraser'),
        selected: _eraser,
        onSelected: _videoReady && !_saving
            ? (selected) => setState(() => _eraser = selected)
            : null,
      ),
    ],
  );

  Widget _landscapeBody() => ColoredBox(
    color: Colors.black,
    child: Stack(
      children: [
        Positioned.fill(
          child: Center(
            child: AspectRatio(aspectRatio: 16 / 9, child: _preview()),
          ),
        ),
        Positioned(
          left: 12,
          top: 12,
          child: SafeArea(
            child: IconButton.filledTonal(
              tooltip: 'Back',
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.arrow_back),
            ),
          ),
        ),
        Positioned(
          right: 12,
          top: 12,
          child: SafeArea(
            child: FilledButton(
              onPressed: _videoReady && !_saving ? _save : null,
              child: const Text('Save'),
            ),
          ),
        ),
        Positioned(
          left: 12,
          right: 12,
          bottom: 8,
          child: SafeArea(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black87,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'Zones',
                        style: TextStyle(color: Colors.white),
                      ),
                      Switch(
                        value: _zone!.enabled,
                        onChanged: _saving || !_videoReady
                            ? null
                            : (enabled) => setState(
                                () => _zone = _zone!.copyWith(enabled: enabled),
                              ),
                      ),
                      _actions(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        if (_saving)
          const Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: LinearProgressIndicator(),
          ),
        if (_error != null)
          Positioned(
            left: 72,
            right: 100,
            top: 8,
            child: SafeArea(
              child: Text(_error!, style: const TextStyle(color: Colors.red)),
            ),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    return Scaffold(
      appBar: landscape
          ? null
          : AppBar(title: const Text('Human Detection Zones')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _zone == null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_error ?? 'Detection zones unavailable.'),
                  TextButton(onPressed: _load, child: const Text('Retry')),
                ],
              ),
            )
          : landscape
          ? _landscapeBody()
          : ListView(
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
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('Draw your zones on the camera image.'),
                ),
                AspectRatio(aspectRatio: 16 / 9, child: _preview()),
                SwitchListTile(
                  title: const Text('Enable detection zones'),
                  value: _zone!.enabled,
                  onChanged: _saving || !_videoReady
                      ? null
                      : (enabled) => setState(
                          () => _zone = _zone!.copyWith(enabled: enabled),
                        ),
                ),
                _actions(),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: FilledButton(
                    onPressed: _videoReady && !_saving ? _save : null,
                    child: const Text('Save'),
                  ),
                ),
              ],
            ),
    );
  }
}

class _ZonePainter extends CustomPainter {
  const _ZonePainter(this.cells);

  final List<bool> cells;

  @override
  void paint(Canvas canvas, Size size) {
    final cellWidth = size.width / DetectionZone.width;
    final cellHeight = size.height / DetectionZone.height;
    final fill = Paint()..color = const Color(0x6637B6FF);
    final stroke = Paint()
      ..color = Colors.white70
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.5;
    for (var row = 0; row < DetectionZone.height; row++) {
      for (var column = 0; column < DetectionZone.width; column++) {
        final rect = Rect.fromLTWH(
          column * cellWidth,
          row * cellHeight,
          cellWidth,
          cellHeight,
        );
        if (cells[row * DetectionZone.width + column]) {
          canvas.drawRect(rect, fill);
        }
        canvas.drawRect(rect, stroke);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ZonePainter oldDelegate) =>
      oldDelegate.cells != cells;
}
