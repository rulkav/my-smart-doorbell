import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:my_smart_door_bell/features/doorbell/history/models/doorbell_event.dart';
import 'package:video_player/video_player.dart';

class EventVideoScreen extends StatefulWidget {
  const EventVideoScreen({required this.event, this.token, super.key});

  final DoorbellEvent event;
  final String? token;

  @override
  State<EventVideoScreen> createState() => _EventVideoScreenState();
}

class _EventVideoScreenState extends State<EventVideoScreen> {
  VideoPlayerController? _controller;
  Object? _error;
  Duration? _dragPosition;
  bool _isSeeking = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final path = widget.event.videoPath!;
    final uri = Uri.tryParse(path);
    final controller =
        uri != null && (uri.scheme == 'http' || uri.scheme == 'https')
        ? VideoPlayerController.networkUrl(
            uri,
            httpHeaders: {'Authorization': 'Bearer ${widget.token ?? ''}'},
          )
        : VideoPlayerController.file(File(path));
    _controller = controller;
    try {
      await controller.initialize();
      if (mounted) {
        controller.addListener(_onPlayerChanged);
        setState(() {});
        await controller.play();
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = error);
      }
    }
  }

  @override
  void dispose() {
    _controller?.removeListener(_onPlayerChanged);
    _controller?.dispose();
    super.dispose();
  }

  void _onPlayerChanged() {
    if (mounted && _dragPosition == null && !_isSeeking) {
      setState(() {});
    }
  }

  String _formatTime(Duration duration) {
    final seconds = duration.inSeconds;
    final minutes = seconds ~/ 60;
    final time = (seconds % 60).toString().padLeft(2, '0');
    if (minutes >= 60) {
      return '${minutes ~/ 60}:${(minutes % 60).toString().padLeft(2, '0')}:$time';
    }
    return '$minutes:$time';
  }

  Future<void> _seekTo(Duration position) async {
    final controller = _controller;
    if (controller == null) {
      return;
    }
    try {
      await controller.seekTo(position);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not seek recording: $error')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSeeking = false;
          _dragPosition = null;
        });
      }
    }
  }

  Future<void> _togglePlayback() async {
    final controller = _controller;
    if (controller == null) {
      return;
    }
    try {
      if (controller.value.isPlaying) {
        await controller.pause();
      } else {
        final value = controller.value;
        if (value.duration > Duration.zero &&
            value.position >= value.duration) {
          await controller.seekTo(Duration.zero);
        }
        await controller.play();
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not control recording: $error')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final duration = controller?.value.duration ?? Duration.zero;
    final durationMs = duration.inMilliseconds;
    final positionMs =
        (_dragPosition ?? controller?.value.position ?? Duration.zero)
            .inMilliseconds
            .clamp(0, durationMs);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.event.cameraName.isEmpty
              ? widget.event.type.label
              : widget.event.cameraName,
        ),
      ),
      body: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(
              child: _error != null
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text('Could not play recording: $_error'),
                    )
                  : controller == null || !controller.value.isInitialized
                  ? const CircularProgressIndicator()
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AspectRatio(
                          aspectRatio: controller.value.aspectRatio,
                          child: VideoPlayer(controller),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Column(
                            children: [
                              Slider(
                                value: positionMs.toDouble(),
                                max: durationMs > 0 ? durationMs.toDouble() : 1,
                                onChangeStart: durationMs > 0 && !_isSeeking
                                    ? (value) => setState(() {
                                        _dragPosition = Duration(
                                          milliseconds: value.round(),
                                        );
                                      })
                                    : null,
                                onChanged: durationMs > 0 && !_isSeeking
                                    ? (value) => setState(() {
                                        _dragPosition = Duration(
                                          milliseconds: value.round(),
                                        );
                                      })
                                    : null,
                                onChangeEnd: durationMs > 0 && !_isSeeking
                                    ? (value) {
                                        final target = Duration(
                                          milliseconds: value.round(),
                                        );
                                        setState(() {
                                          _dragPosition = target;
                                          _isSeeking = true;
                                        });
                                        _seekTo(target);
                                      }
                                    : null,
                              ),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    _formatTime(
                                      Duration(milliseconds: positionMs),
                                    ),
                                  ),
                                  Text(_formatTime(duration)),
                                ],
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: Icon(
                            controller.value.isPlaying
                                ? Icons.pause
                                : Icons.play_arrow,
                          ),
                          onPressed: _togglePlayback,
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
