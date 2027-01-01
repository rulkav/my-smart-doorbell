import 'dart:async';
import 'dart:io';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:my_smart_door_bell/common/di/injector_module.dart';
import 'package:my_smart_door_bell/common/router.dart';
import 'package:my_smart_door_bell/features/doorbell/history/bloc/history_filter_cubit.dart';
import 'package:my_smart_door_bell/features/doorbell/history/models/doorbell_event.dart';
import 'package:my_smart_door_bell/features/doorbell/history/models/event_day.dart';
import 'package:my_smart_door_bell/features/doorbell/history/services/doorbell_events_store.dart';
import 'package:my_smart_door_bell/features/doorbell/history/services/local_receiver_client.dart';
import 'package:my_smart_door_bell/features/doorbell/history/widgets/event_history_widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

/// Locally stored doorbell event history: doorbell rings, motion
/// detections, and live capture sessions. Mirrors the Aiwit app's
/// events screen with day grouping and type filter chips.
class DoorbellEventsScreen extends StatefulWidget {
  const DoorbellEventsScreen({super.key});

  @override
  State<DoorbellEventsScreen> createState() => _DoorbellEventsScreenState();
}

class _DoorbellEventsScreenState extends State<DoorbellEventsScreen> {
  DoorbellEventsStore get _store =>
      InjectorModule.locator<DoorbellEventsStore>();

  final _filterCubit = HistoryFilterCubit();
  final _receiver = LocalReceiverClient();
  Map<String, String> _remoteTokens = const {};
  List<DoorbellEvent> _remoteEvents = const [];
  String? _remoteError;
  Timer? _refreshTimer;
  bool _remoteLoading = false;
  DateTime? _selectedDay;
  DoorbellEvent? _selectedEvent;
  VideoPlayerController? _player;
  String? _playerError;

  @override
  void initState() {
    super.initState();
    _loadRemote();
    unawaited(_prunePhoneHistory());
    _refreshTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => _loadRemote(),
    );
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _filterCubit.close();
    _player?.dispose();
    super.dispose();
  }

  Future<void> _loadRemote() async {
    if (_remoteLoading) {
      return;
    }
    _remoteLoading = true;
    try {
      final settings = await _receiver.allSettings();
      final events = <DoorbellEvent>[];
      final tokens = <String, String>{};
      final errors = <String>[];
      for (final source in settings.where((source) => source.isConfigured)) {
        try {
          final fetched = await _receiver.events(source);
          events.addAll(fetched);
          for (final event in fetched) {
            tokens[event.id] = source.token;
          }
        } catch (error) {
          errors.add(
            '${source.cameraName.isEmpty ? source.url : source.cameraName}: $error',
          );
        }
      }
      if (mounted) {
        setState(() {
          _remoteEvents = events;
          _remoteTokens = tokens;
          _remoteError = errors.isEmpty ? null : errors.join('\n');
        });
        if (_selectedEvent == null) {
          for (final event in events) {
            final path = event.videoPath;
            if (path != null &&
                (path.endsWith('.mp4') || path.contains('/video/'))) {
              unawaited(_selectEvent(event));
              break;
            }
          }
        }
      }
    } catch (error) {
      if (mounted) {
        setState(() => _remoteError = error.toString());
      }
    } finally {
      _remoteLoading = false;
    }
  }

  Future<void> _prunePhoneHistory() async {
    final root = await getExternalStorageDirectory();
    if (root == null) {
      return;
    }
    final recordings = '${root.path}/recordings/';
    final now = DateTime.now();
    for (final event in _store.events) {
      final policy = await _receiver.cachedHistorySettings(event.cameraId);
      if (now.difference(event.startedAt).inDays < policy.days) {
        continue;
      }
      final path = event.videoPath;
      if (path != null &&
          path.startsWith(recordings) &&
          path.endsWith('.mp4')) {
        try {
          await File(path).delete();
        } on FileSystemException {
          // The metadata can still expire when its clip was already removed.
        }
        final thumbnail = path.replaceFirst(RegExp(r'\.mp4$'), '.jpg');
        try {
          await File(thumbnail).delete();
        } on FileSystemException {
          // Older recordings may not have a thumbnail.
        }
      }
      await _store.delete(event.id);
    }
  }

  Future<void> _configureReceiver() async {
    await context.push(doorbellSettingsRoute);
    if (mounted) {
      await _loadRemote();
    }
  }

  void _openEvent(DoorbellEvent event) {
    final path = event.videoPath;
    if (path == null ||
        !path.toLowerCase().endsWith('.mp4') && !path.contains('/video/')) {
      if (path?.toLowerCase().endsWith('.vctp') ?? false) {
        showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('No video in this capture'),
            content: const Text(
              'Older Phone captures were saved as raw packets, not a playable video. '
              'New Phone captures are saved as MP4.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('OK'),
              ),
            ],
          ),
        );
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('This event has no playable local video.'),
        ),
      );
      return;
    }
    _selectEvent(event);
  }

  Future<void> _selectEvent(DoorbellEvent event) async {
    final previous = _player;
    _player = null;
    await previous?.dispose();
    if (!mounted) {
      return;
    }
    setState(() {
      _selectedEvent = event;
      _playerError = null;
    });
    final path = event.videoPath!;
    final uri = Uri.tryParse(path);
    final player =
        uri != null && (uri.scheme == 'http' || uri.scheme == 'https')
        ? VideoPlayerController.networkUrl(
            uri,
            httpHeaders: {
              'Authorization': 'Bearer ${_remoteTokens[event.id] ?? ''}',
            },
          )
        : VideoPlayerController.file(File(path));
    _player = player;
    try {
      await player.initialize();
      if (!mounted || _player != player) {
        return;
      }
      player.addListener(_onPlayerChanged);
      setState(() {});
      await player.play();
    } catch (error) {
      if (mounted && _player == player) {
        setState(() => _playerError = error.toString());
      }
    }
  }

  void _onPlayerChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  Widget _videoPanel() {
    final player = _player;
    final ready = player?.value.isInitialized == true;
    return Column(
      children: [
        AspectRatio(
          aspectRatio: 16 / 9,
          child: ColoredBox(
            color: Colors.black,
            child: ready
                ? Stack(
                    children: [
                      Center(
                        child: AspectRatio(
                          aspectRatio: player!.value.aspectRatio,
                          child: VideoPlayer(player),
                        ),
                      ),
                      Center(
                        child: IconButton.filledTonal(
                          icon: Icon(
                            player.value.isPlaying
                                ? Icons.pause
                                : Icons.play_arrow,
                          ),
                          onPressed: () => player.value.isPlaying
                              ? player.pause()
                              : player.play(),
                        ),
                      ),
                    ],
                  )
                : Center(
                    child: Text(
                      _playerError ??
                          (_selectedEvent == null
                              ? 'Select an event to play its video'
                              : 'Loading video…'),
                      style: const TextStyle(color: Colors.white),
                    ),
                  ),
          ),
        ),
        if (ready)
          Slider(
            value: player!.value.position.inMilliseconds
                .clamp(0, player.value.duration.inMilliseconds)
                .toDouble(),
            max: player.value.duration.inMilliseconds > 0
                ? player.value.duration.inMilliseconds.toDouble()
                : 1,
            onChanged: (value) =>
                player.seekTo(Duration(milliseconds: value.round())),
          ),
      ],
    );
  }

  DateTime _day(DateTime value) {
    final local = value.toLocal();
    return DateTime(local.year, local.month, local.day);
  }

  Future<void> _pickDay(List<DoorbellEvent> events, DateTime current) async {
    final chosen = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: _day(events.last.startedAt),
      lastDate: _day(events.first.startedAt),
    );
    if (chosen != null && mounted) {
      setState(() => _selectedDay = chosen);
    }
  }

  List<DoorbellEvent> _applyFilter(
    List<DoorbellEvent> events,
    DoorbellEventType? filter,
  ) {
    if (filter == null) {
      return events;
    }
    return events
        .where((event) => event.type == filter)
        .toList(growable: false);
  }

  Future<void> _confirmClear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear phone history'),
        content: const Text(
          'Delete events stored on this phone? Recordings on the local receiver remain available.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (confirmed ?? false) {
      await _store.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = _store;
    return Scaffold(
      backgroundColor: const Color(0xFFF3F4F6),
      appBar: AppBar(
        backgroundColor: Colors.white,
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: const Text('Events'),
        actions: [
          IconButton(
            tooltip: 'Local receiver settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: _configureReceiver,
          ),
          IconButton(
            tooltip: 'Refresh recordings',
            icon: const Icon(Icons.refresh),
            onPressed: _loadRemote,
          ),
          IconButton(
            tooltip: 'Clear phone history',
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: _confirmClear,
          ),
        ],
      ),
      body: BlocBuilder<HistoryFilterCubit, DoorbellEventType?>(
        bloc: _filterCubit,
        builder: (context, filter) => Column(
          children: [
            _videoPanel(),
            if (_remoteError != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  'Receiver unavailable: $_remoteError',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            Expanded(
              child: StreamBuilder<List<DoorbellEvent>>(
                initialData: store.events,
                stream: store.eventChanges,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return EventsEmptyState(
                      title: 'Could not load events',
                      message: snapshot.error.toString(),
                    );
                  }
                  final local = snapshot.data ?? const <DoorbellEvent>[];
                  final events = _applyFilter(
                    [...local, ..._remoteEvents]
                      ..sort((a, b) => b.startedAt.compareTo(a.startedAt)),
                    filter,
                  );
                  if (events.isEmpty) {
                    return EventsEmptyState(
                      title: filter == null
                          ? 'No events yet'
                          : 'No ${filter.label.toLowerCase()} events',
                      message:
                          'Configure the local receiver to see recordings from '
                          'your computer or server.',
                    );
                  }
                  final selected = _selectedDay ?? _day(events.first.startedAt);
                  final dayEvents = events
                      .where((event) => _day(event.startedAt) == selected)
                      .toList();
                  final week = [
                    for (var offset = -5; offset <= 1; offset++)
                      selected.add(Duration(days: offset)),
                  ];
                  return Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: ListTile(
                              title: Text(
                                '${selected.year}/${selected.month.toString().padLeft(2, '0')}/${selected.day.toString().padLeft(2, '0')}',
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              trailing: const Icon(Icons.arrow_drop_down),
                              onTap: () => _pickDay(events, selected),
                            ),
                          ),
                          EventFilterBar(
                            selected: filter,
                            onSelected: _filterCubit.select,
                          ),
                        ],
                      ),
                      SizedBox(
                        height: 62,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          children: [
                            for (final date in week)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  label: Text(
                                    '${date.day}',
                                    style: const TextStyle(fontSize: 14),
                                  ),
                                  selected: date == selected,
                                  onSelected: (_) =>
                                      setState(() => _selectedDay = date),
                                ),
                              ),
                          ],
                        ),
                      ),
                      ListTile(
                        dense: true,
                        title: Text(
                          '${selected.year}/${selected.month.toString().padLeft(2, '0')}/${selected.day.toString().padLeft(2, '0')}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.grey,
                          ),
                        ),
                        trailing: Text(
                          '${dayEvents.length} video(s) in total',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.grey,
                          ),
                        ),
                      ),
                      Expanded(
                        child: dayEvents.isEmpty
                            ? const EventsEmptyState(
                                title: 'No events',
                                message: 'No recordings on this date.',
                              )
                            : EventList(
                                days: groupEventsByDay(dayEvents),
                                onOpen: _openEvent,
                                remoteIds: _remoteEvents
                                    .map((event) => event.id)
                                    .toSet(),
                                selectedId: _selectedEvent?.id,
                                remoteTokens: _remoteTokens,
                              ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
