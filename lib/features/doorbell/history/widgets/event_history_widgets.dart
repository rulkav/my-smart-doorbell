import 'dart:io';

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
    final options = <(DoorbellEventType?, String, IconData)>[
      (null, 'All', Icons.grid_view_rounded),
      (DoorbellEventType.ring, 'Doorbell', Icons.notifications_outlined),
      (DoorbellEventType.motion, 'Motion', Icons.directions_run),
      (DoorbellEventType.phone, 'Phone', Icons.videocam_outlined),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          for (final (value, label, icon) in options)
            IconButton(
              tooltip: label,
              icon: Icon(
                icon,
                color: selected == value
                    ? const Color(0xFF4777FF)
                    : Colors.grey,
              ),
              onPressed: () => onSelected(value),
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
    this.selectedId,
    this.remoteTokens = const {},
  });

  final List<EventDay> days;
  final ValueChanged<DoorbellEvent> onOpen;
  final Set<String> remoteIds;
  final String? selectedId;
  final Map<String, String> remoteTokens;

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        for (final day in days) ...[
          for (final event in day.events)
            EventTile(
              event: event,
              onOpen: onOpen,
              isRemote: remoteIds.contains(event.id),
              selected: selectedId == event.id,
              token: remoteTokens[event.id],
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
    this.selected = false,
    this.token,
  });

  final DoorbellEvent event;
  final ValueChanged<DoorbellEvent> onOpen;
  final bool isRemote;
  final bool selected;
  final String? token;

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
    final thumbnail = event.thumbnailPath;
    final localThumbnail = event.videoPath?.replaceFirst(
      RegExp(r'\.mp4$'),
      '.jpg',
    );
    final preview = thumbnail != null
        ? Image.network(
            thumbnail,
            headers: {'Authorization': 'Bearer ${token ?? ''}'},
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => Icon(_icon, color: color),
          )
        : localThumbnail != null && !localThumbnail.startsWith('http')
        ? Image.file(
            File(localThumbnail),
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => Icon(_icon, color: color),
          )
        : Icon(_icon, color: color);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        children: [
          SizedBox(
            width: 62,
            child: Column(
              children: [
                Text(
                  _formatTime(event.startedAt.toLocal()),
                  style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
                Icon(_icon, color: color, size: 20),
              ],
            ),
          ),
          Expanded(
            child: Card(
              color: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: selected
                    ? BorderSide(color: color, width: 2)
                    : BorderSide.none,
              ),
              child: ListTile(
                onTap: () => onOpen(event),
                leading: SizedBox(
                  width: 96,
                  height: 60,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: ColoredBox(
                      color: const Color(0xFFE5E9F2),
                      child: preview,
                    ),
                  ),
                ),
                title: Text(
                  event.cameraName.isEmpty
                      ? 'Unknown camera'
                      : event.cameraName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  details.skip(1).join(' · '),
                  style: const TextStyle(fontSize: 12),
                ),
                trailing: isRemote
                    ? null
                    : IconButton(
                        tooltip: 'Delete event',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => _delete(context),
                      ),
              ),
            ),
          ),
        ],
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
