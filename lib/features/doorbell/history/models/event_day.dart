import 'doorbell_event.dart';

class EventDay {
  const EventDay({required this.label, required this.events});

  final String label;
  final List<DoorbellEvent> events;
}

/// Groups events by calendar day, newest day first.
List<EventDay> groupEventsByDay(List<DoorbellEvent> events) {
  final days = <DateTime, List<DoorbellEvent>>{};
  for (final event in events) {
    final localTime = event.startedAt.toLocal();
    final day = DateTime(localTime.year, localTime.month, localTime.day);
    days.putIfAbsent(day, () => []).add(event);
  }
  final sortedDays = days.keys.toList()..sort((a, b) => b.compareTo(a));
  return [
    for (final day in sortedDays)
      EventDay(label: _dayLabel(day), events: days[day]!),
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
