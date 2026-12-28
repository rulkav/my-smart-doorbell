import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:my_smart_door_bell/common/di/injector_module.dart';
import 'package:my_smart_door_bell/features/doorbell/history/bloc/history_filter_cubit.dart';
import 'package:my_smart_door_bell/features/doorbell/history/models/doorbell_event.dart';
import 'package:my_smart_door_bell/features/doorbell/history/models/event_day.dart';
import 'package:my_smart_door_bell/features/doorbell/history/models/local_receiver_settings.dart';
import 'package:my_smart_door_bell/features/doorbell/history/screens/event_video_screen.dart';
import 'package:my_smart_door_bell/features/doorbell/history/services/doorbell_events_store.dart';
import 'package:my_smart_door_bell/features/doorbell/history/services/local_receiver_client.dart';
import 'package:my_smart_door_bell/features/doorbell/history/widgets/event_history_widgets.dart';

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
  LocalReceiverSettings _receiverSettings = const LocalReceiverSettings(
    url: '',
    token: '',
  );
  List<DoorbellEvent> _remoteEvents = const [];
  String? _remoteError;
  Timer? _refreshTimer;
  bool _remoteLoading = false;

  @override
  void initState() {
    super.initState();
    _loadRemote();
    _refreshTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => _loadRemote(),
    );
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _filterCubit.close();
    super.dispose();
  }

  Future<void> _loadRemote() async {
    if (_remoteLoading) {
      return;
    }
    _remoteLoading = true;
    try {
      final settings = await _receiver.settings();
      final events = await _receiver.events(settings);
      if (mounted) {
        setState(() {
          _receiverSettings = settings;
          _remoteEvents = events;
          _remoteError = null;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() => _remoteError = error.toString());
      }
    } finally {
      _remoteLoading = false;
    }
  }

  Future<void> _configureReceiver() async {
    final url = TextEditingController(text: _receiverSettings.url);
    final token = TextEditingController(text: _receiverSettings.token);
    final settings = await showDialog<LocalReceiverSettings>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Local recording receiver'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Enter the address of the computer or server that saves recordings.',
            ),
            TextField(
              controller: url,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Receiver URL',
                hintText: 'http://192.168.1.10:8765',
              ),
            ),
            TextField(
              controller: token,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Access key'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(
              context,
              LocalReceiverSettings(
                url: url.text.trim(),
                token: token.text.trim(),
              ),
            ),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    url.dispose();
    token.dispose();
    if (settings == null) {
      return;
    }
    try {
      await _receiver.save(settings);
      await _loadRemote();
    } catch (error) {
      if (mounted) {
        setState(() => _remoteError = error.toString());
      }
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
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            EventVideoScreen(event: event, token: _receiverSettings.token),
      ),
    );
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
      appBar: AppBar(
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
            if (_remoteError != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  'Receiver: $_remoteError',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            EventFilterBar(selected: filter, onSelected: _filterCubit.select),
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
                  return EventList(
                    days: groupEventsByDay(events),
                    onOpen: _openEvent,
                    remoteIds: _remoteEvents.map((event) => event.id).toSet(),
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
