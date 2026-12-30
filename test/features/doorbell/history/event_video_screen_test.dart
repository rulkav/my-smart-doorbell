import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:my_smart_door_bell/features/doorbell/history/models/doorbell_event.dart';
import 'package:my_smart_door_bell/features/doorbell/history/screens/event_video_screen.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

class _VideoPlatform extends VideoPlayerPlatform {
  final _events = StreamController<VideoEvent>();
  Duration position = Duration.zero;
  Duration? seekTarget;
  Completer<void>? pendingSeek;
  int playCalls = 0;

  void complete() {
    _events.add(VideoEvent(eventType: VideoEventType.completed));
  }

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    _events.add(
      VideoEvent(
        eventType: VideoEventType.initialized,
        duration: const Duration(seconds: 10),
        size: const Size(100, 100),
      ),
    );
    return 1;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => _events.stream;

  @override
  Widget buildView(int playerId) => const SizedBox();

  @override
  Future<Duration> getPosition(int playerId) async => position;

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    seekTarget = position;
    await pendingSeek?.future;
    this.position = position;
  }

  @override
  Future<void> play(int playerId) async {
    playCalls++;
  }

  @override
  Future<void> pause(int playerId) async {}

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<void> dispose(int playerId) async {
    await _events.close();
  }
}

DoorbellEvent _event() => DoorbellEvent(
  id: 'event-1',
  cameraId: 'camera-1',
  cameraName: 'Front door',
  type: DoorbellEventType.ring,
  startedAt: DateTime(2026),
  videoPath: 'https://example.test/recording.mp4',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final originalPlatform = VideoPlayerPlatform.instance;
  late _VideoPlatform platform;

  setUp(() {
    platform = _VideoPlatform();
    VideoPlayerPlatform.instance = platform;
  });

  tearDown(() {
    VideoPlayerPlatform.instance = originalPlatform;
  });

  testWidgets('seek bar holds dragged position until the player seeks', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: EventVideoScreen(event: _event())),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('0:00'), findsOneWidget);
    expect(find.text('0:10'), findsOneWidget);

    platform.position = const Duration(seconds: 2);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('0:02'), findsOneWidget);

    platform.pendingSeek = Completer<void>();
    var slider = tester.widget<Slider>(find.byType(Slider));
    slider.onChangeStart!(5000);
    slider.onChanged!(5000);
    await tester.pump();
    expect(find.text('0:05'), findsOneWidget);

    slider = tester.widget<Slider>(find.byType(Slider));
    slider.onChangeEnd!(5000);
    await tester.pump();
    expect(platform.seekTarget, const Duration(seconds: 5));
    expect(find.text('0:05'), findsOneWidget);
    expect(tester.widget<Slider>(find.byType(Slider)).onChanged, isNull);

    platform.pendingSeek!.complete();
    await tester.pump();
    await tester.pump();
    expect(tester.widget<Slider>(find.byType(Slider)).value, 5000);
    expect(tester.widget<Slider>(find.byType(Slider)).onChanged, isNotNull);
  });

  testWidgets('failed seek returns to the confirmed player position', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: EventVideoScreen(event: _event())),
    );
    await tester.pump();
    await tester.pump();

    platform.pendingSeek = Completer<void>();
    final slider = tester.widget<Slider>(find.byType(Slider));
    slider.onChangeStart!(7000);
    slider.onChanged!(7000);
    slider.onChangeEnd!(7000);
    await tester.pump();
    expect(find.text('0:07'), findsOneWidget);

    platform.pendingSeek!.completeError(StateError('seek failed'));
    await tester.pump();
    await tester.pump();
    expect(find.text('0:00'), findsOneWidget);
    expect(find.textContaining('Could not seek recording'), findsOneWidget);
    expect(tester.widget<Slider>(find.byType(Slider)).onChanged, isNotNull);
  });

  testWidgets('play after completion starts the recording from zero', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: EventVideoScreen(event: _event())),
    );
    await tester.pump();
    await tester.pump();
    expect(platform.playCalls, 1);

    platform.position = const Duration(seconds: 10);
    platform.complete();
    await tester.pump();
    await tester.pump();
    expect(find.text('0:10'), findsNWidgets(2));

    await tester.ensureVisible(find.byIcon(Icons.play_arrow));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.play_arrow));
    await tester.pump();
    expect(platform.seekTarget, Duration.zero);
    expect(platform.playCalls, 2);
    expect(find.text('0:00'), findsOneWidget);
  });
}
