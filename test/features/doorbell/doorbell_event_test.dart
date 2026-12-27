import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:my_smart_door_bell/features/doorbell/history/models/doorbell_event.dart';
import 'package:my_smart_door_bell/features/doorbell/history/services/doorbell_events_store.dart';

DoorbellEvent _event({
  String id = 'event-1',
  DoorbellEventType type = DoorbellEventType.ring,
  DateTime? startedAt,
  String cameraId = 'cam-1',
  String cameraName = 'Front door',
  Duration? duration,
  String? videoPath,
}) {
  return DoorbellEvent(
    id: id,
    cameraId: cameraId,
    cameraName: cameraName,
    type: type,
    startedAt: startedAt ?? DateTime.parse('2026-12-26T10:00:00.000'),
    duration: duration,
    videoPath: videoPath,
  );
}

void main() {
  group('DoorbellEvent', () {
    test('round-trips through a Hive-compatible map', () {
      final event = _event(
        id: 'round-trip',
        type: DoorbellEventType.motion,
        duration: const Duration(minutes: 1, seconds: 23),
        videoPath: '/tmp/capture.vctp',
      );

      expect(DoorbellEvent.fromMap(event.toMap()), event);
    });

    test('fromName resolves known types and rejects unknown ones', () {
      expect(DoorbellEventType.fromName('ring'), DoorbellEventType.ring);
      expect(DoorbellEventType.fromName('motion'), DoorbellEventType.motion);
      expect(DoorbellEventType.fromName('phone'), DoorbellEventType.phone);
      expect(DoorbellEventType.fromName('pir'), isNull);
      expect(DoorbellEventType.fromName(null), isNull);
    });

    test('labels match the events screen filters', () {
      expect(DoorbellEventType.ring.label, 'Doorbell');
      expect(DoorbellEventType.motion.label, 'Motion');
      expect(DoorbellEventType.phone.label, 'Phone');
    });

    test('fromMap rejects entries without an id, type, or start time', () {
      expect(
        () => DoorbellEvent.fromMap({'type': 'ring', 'startedAt': '2026-01-01T00:00:00.000'}),
        throwsFormatException,
      );
      expect(
        () => DoorbellEvent.fromMap({'id': 'x', 'startedAt': '2026-01-01T00:00:00.000'}),
        throwsFormatException,
      );
      expect(
        () => DoorbellEvent.fromMap({'id': 'x', 'type': 'weird', 'startedAt': '2026-01-01T00:00:00.000'}),
        throwsFormatException,
      );
    });

    test('newId produces unique ids', () {
      final ids = {for (var i = 0; i < 100; i++) DoorbellEvent.newId()};
      expect(ids, hasLength(100));
    });
  });

  group('DoorbellEventsStore', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('doorbell_store_test');
      Hive.init(tempDir.path);
    });

    tearDown(() async {
      await Hive.deleteFromDisk();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('initialize opens the events box', () async {
      final store = DoorbellEventsStore();
      expect(store.isInitialized, isFalse);

      await store.initialize();

      expect(store.isInitialized, isTrue);
      expect(Hive.isBoxOpen(DoorbellEventsStore.boxName), isTrue);
    });

    test('add stores events and lists them newest first', () async {
      final store = DoorbellEventsStore();
      await store.initialize();

      await store.add(
        _event(id: 'older', startedAt: DateTime.parse('2026-01-01T08:00:00')),
      );
      await store.add(
        _event(id: 'newest', startedAt: DateTime.parse('2026-06-01T08:00:00')),
      );
      await store.add(
        _event(id: 'middle', startedAt: DateTime.parse('2026-03-01T08:00:00')),
      );

      expect(store.events.map((event) => event.id), [
        'newest',
        'middle',
        'older',
      ]);
    });

    test('delete removes a single event', () async {
      final store = DoorbellEventsStore();
      await store.initialize();
      await store.add(_event(id: 'keep'));
      await store.add(_event(id: 'drop'));

      await store.delete('drop');

      expect(store.events.map((event) => event.id), ['keep']);
    });

    test('clear removes every event', () async {
      final store = DoorbellEventsStore();
      await store.initialize();
      await store.add(_event(id: 'a'));
      await store.add(_event(id: 'b'));

      await store.clear();

      expect(store.events, isEmpty);
    });

    test('eventChanges emits the full list after add and delete', () async {
      final store = DoorbellEventsStore();
      await store.initialize();
      final emissions = <List<DoorbellEvent>>[];
      final subscription = store.eventChanges.listen(emissions.add);

      await store.add(_event(id: 'a'));
      await pumpEventQueue();
      await store.delete('a');
      await pumpEventQueue();
      await subscription.cancel();

      expect(emissions, [
        [_event(id: 'a')],
        isEmpty,
      ]);
    });

    test('events survive a Hive restart', () async {
      final store = DoorbellEventsStore();
      await store.initialize();
      await store.add(
        _event(id: 'persisted', videoPath: '/tmp/capture.vctp'),
      );

      await Hive.close();

      final reopened = DoorbellEventsStore();
      await reopened.initialize();

      final events = reopened.events;
      expect(events, hasLength(1));
      expect(events.single.id, 'persisted');
      expect(events.single.videoPath, '/tmp/capture.vctp');
    });

    test('corrupted entries are skipped instead of breaking the history', () async {
      final store = DoorbellEventsStore();
      await store.initialize();
      await Hive.openBox<Map<dynamic, dynamic>>(DoorbellEventsStore.boxName);
      await store.add(_event(id: 'good'));
      final box = Hive.box<Map<dynamic, dynamic>>(DoorbellEventsStore.boxName);
      await box.put('corrupted', {'id': 42});

      expect(store.events.map((event) => event.id), ['good']);
    });
  });
}
