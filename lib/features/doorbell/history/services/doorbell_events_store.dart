import 'package:hive_flutter/hive_flutter.dart';
import 'package:my_smart_door_bell/features/doorbell/history/models/doorbell_event.dart';

/// Local, on-device storage of doorbell events.
///
/// Events (doorbell rings, motion detections, live capture sessions) are
/// persisted as JSON-compatible maps in a Hive box, so the history survives
/// app restarts without any network access.
class DoorbellEventsStore {
  static const String boxName = 'doorbell_events';

  Box<Map<dynamic, dynamic>>? _box;

  /// Whether the Hive box has been opened.
  bool get isInitialized => _box != null;

  /// Opens the events box. Requires [Hive.initFlutter] (or [Hive.init])
  /// to have run first; [ThemeBox.initialize] performs that step.
  Future<void> initialize() async {
    _box ??= await Hive.openBox<Map<dynamic, dynamic>>(boxName);
  }

  /// All stored events, newest first.
  List<DoorbellEvent> get events {
    final box = _box;
    if (box == null) {
      return const [];
    }
    final events = <DoorbellEvent>[];
    for (final value in box.values) {
      try {
        events.add(DoorbellEvent.fromMap(value));
      } on FormatException {
        // Skip corrupted entries instead of breaking the whole history.
      }
    }
    events.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    return events;
  }

  /// Emits whenever an event is added, deleted, or the history is cleared.
  Stream<BoxEvent> get changes {
    final box = _box;
    return box?.watch() ?? const Stream<BoxEvent>.empty();
  }

  /// Emits the full (newest-first) event list whenever the box changes.
  Stream<List<DoorbellEvent>> get eventChanges => changes.map((_) => events);

  Future<void> add(DoorbellEvent event) async {
    await _requireBox().put(event.id, event.toMap());
  }

  Future<void> delete(String id) async {
    await _requireBox().delete(id);
  }

  Future<void> clear() async {
    await _requireBox().clear();
  }

  Box<Map<dynamic, dynamic>> _requireBox() {
    final box = _box;
    if (box == null) {
      throw StateError(
        'DoorbellEventsStore is not initialized. '
        'Call initialize() before using the store.',
      );
    }
    return box;
  }
}
