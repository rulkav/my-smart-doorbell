import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../common/di/injector_module.dart';
import 'doorbell_event.dart';
import 'doorbell_events_store.dart';
import 'event_video_screen.dart';
import 'local_receiver_client.dart';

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

  DoorbellEventType? _filter;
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
    super.dispose();
  }

  Future<void> _loadRemote() async {
    if (_remoteLoading) return;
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

  List<DoorbellEvent> _applyFilter(List<DoorbellEvent> events) {
    final filter = _filter;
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
      body: Column(
        children: [
          if (_remoteError != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                'Receiver: $_remoteError',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          _FilterBar(
            selected: _filter,
            onSelected: (type) => setState(() => _filter = type),
          ),
          Expanded(
            child: StreamBuilder<List<DoorbellEvent>>(
              initialData: store.events,
              stream: store.eventChanges,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return _EmptyState(
                    title: 'Could not load events',
                    message: snapshot.error.toString(),
                  );
                }
                final local = snapshot.data ?? const <DoorbellEvent>[];
                final events = _applyFilter(
                  [...local, ..._remoteEvents]
                    ..sort((a, b) => b.startedAt.compareTo(a.startedAt)),
                );
                if (events.isEmpty) {
                  return _EmptyState(
                    title: _filter == null
                        ? 'No events yet'
                        : 'No ${_filter!.label.toLowerCase()} events',
                    message:
                        'Configure the local receiver to see recordings from '
                        'your computer or server.',
                  );
                }
                return _EventList(
                  days: _groupByDay(events),
                  onOpen: _openEvent,
                  remoteIds: _remoteEvents.map((event) => event.id).toSet(),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _EventDay {
  const _EventDay({required this.label, required this.events});

  final String label;
  final List<DoorbellEvent> events;
}

/// Groups events by calendar day, newest day first.
List<_EventDay> _groupByDay(List<DoorbellEvent> events) {
  final days = <DateTime, List<DoorbellEvent>>{};
  for (final event in events) {
    final localTime = event.startedAt.toLocal();
    final day = DateTime(localTime.year, localTime.month, localTime.day);
    days.putIfAbsent(day, () => []).add(event);
  }
  final sortedDays = days.keys.toList()..sort((a, b) => b.compareTo(a));
  return [
    for (final day in sortedDays)
      _EventDay(label: _dayLabel(day), events: days[day]!),
  ];
}

String _dayLabel(DateTime day) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  if (day == today) {
    return 'Today';
  }
  if (day == DateTime(today.year, today.month, today.day - 1)) {
    return 'Yesterday';
  }
  return '${day.month}/${day.day}/${day.year}';
}

class _FilterBar extends StatelessWidget {
  const _FilterBar({required this.selected, required this.onSelected});

  final DoorbellEventType? selected;
  final ValueChanged<DoorbellEventType?> onSelected;

  @override
  Widget build(BuildContext context) {
    final options = <(DoorbellEventType?, String)>[
      (null, 'All'),
      for (final type in DoorbellEventType.values) (type, type.label),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          for (final (value, label) in options)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(label),
                selected: selected == value,
                onSelected: (_) => onSelected(value),
              ),
            ),
        ],
      ),
    );
  }
}

class _EventList extends StatelessWidget {
  const _EventList({
    required this.days,
    required this.onOpen,
    required this.remoteIds,
  });

  final List<_EventDay> days;
  final ValueChanged<DoorbellEvent> onOpen;
  final Set<String> remoteIds;

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        for (final day in days) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              day.label,
              style: Theme.of(context).textTheme.labelLarge,
            ),
          ),
          for (final event in day.events)
            _EventTile(
              event: event,
              onOpen: onOpen,
              isRemote: remoteIds.contains(event.id),
            ),
        ],
      ],
    );
  }
}

class _EventTile extends StatelessWidget {
  const _EventTile({
    required this.event,
    required this.onOpen,
    required this.isRemote,
  });

  final DoorbellEvent event;
  final ValueChanged<DoorbellEvent> onOpen;
  final bool isRemote;

  IconData get _icon => switch (event.type) {
    DoorbellEventType.ring => Icons.doorbell,
    DoorbellEventType.motion => Icons.sensors,
    DoorbellEventType.phone => Icons.phone,
  };

  Color _color(ColorScheme scheme) => switch (event.type) {
    DoorbellEventType.ring => scheme.primary,
    DoorbellEventType.motion => scheme.tertiary,
    DoorbellEventType.phone => scheme.secondary,
  };

  String _formatTime(DateTime time) =>
      '${time.hour.toString().padLeft(2, '0')}:'
      '${time.minute.toString().padLeft(2, '0')}';

  String _formatDuration(Duration duration) {
    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds % 60;
    if (minutes == 0) {
      return '${seconds}s';
    }
    return '${minutes}m ${seconds}s';
  }

  @override
  Widget build(BuildContext context) {
    final color = _color(Theme.of(context).colorScheme);
    final path = event.videoPath;
    final playable =
        path != null &&
        (path.toLowerCase().endsWith('.mp4') || path.contains('/video/'));
    final details = <String>[
      _formatTime(event.startedAt.toLocal()),
      event.type.label,
      if (event.duration != null) _formatDuration(event.duration!),
      if (!playable) 'No video saved',
    ];
    return ListTile(
      onTap: () => onOpen(event),
      leading: CircleAvatar(
        backgroundColor: color.withValues(alpha: 0.15),
        child: Icon(_icon, color: color),
      ),
      title: Text(
        event.cameraName.isEmpty ? 'Unknown camera' : event.cameraName,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(details.join(' · ')),
      trailing: isRemote
          ? const Icon(Icons.play_circle_outline)
          : IconButton(
              tooltip: 'Delete event',
              icon: const Icon(Icons.delete_outline),
              onPressed: () => _delete(context),
            ),
    );
  }

  Future<void> _delete(BuildContext context) =>
      InjectorModule.locator<DoorbellEventsStore>().delete(event.id);
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.title, required this.message});

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.inbox_outlined, size: 56, color: theme.hintColor),
            const SizedBox(height: 12),
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.hintColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
