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
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.event.cameraName.isEmpty
              ? widget.event.type.label
              : widget.event.cameraName,
        ),
      ),
      body: Center(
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
                  IconButton(
                    icon: Icon(
                      controller.value.isPlaying
                          ? Icons.pause
                          : Icons.play_arrow,
                    ),
                    onPressed: () async {
                      if (controller.value.isPlaying) {
                        await controller.pause();
                      } else {
                        await controller.play();
                      }
                      if (mounted) {
                        setState(() {});
                      }
                    },
                  ),
                ],
              ),
      ),
    );
  }
}
