import 'package:material_ui/material_ui.dart';
import 'package:my_smart_door_bell/common/di/injector_module.dart';
import 'package:my_smart_door_bell/features/doorbell/history/models/doorbell_event.dart';
import 'package:my_smart_door_bell/features/doorbell/history/models/event_day.dart';
import 'package:my_smart_door_bell/features/doorbell/history/services/doorbell_events_store.dart';

class EventFilterBar extends StatelessWidget {
  const EventFilterBar({required this.selected, required this.onSelected});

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

class EventList extends StatelessWidget {
  const EventList({
    required this.days,
    required this.onOpen,
    required this.remoteIds,
  });

  final List<EventDay> days;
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
            EventTile(
              event: event,
              onOpen: onOpen,
              isRemote: remoteIds.contains(event.id),
            ),
        ],
      ],
    );
  }
}

class EventTile extends StatelessWidget {
  const EventTile({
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

class EventsEmptyState extends StatelessWidget {
  const EventsEmptyState({required this.title, required this.message});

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
