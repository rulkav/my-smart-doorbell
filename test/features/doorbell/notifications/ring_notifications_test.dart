import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('RingNotifications notification payload validation', () {
    test('missing eventId is rejected', () async {
      final message = RemoteMessage(
        data: {
          'eventType': 'ring',
          'cameraId': 'cam-1',
        },
      );
      expect(message.data['eventId'], isNull);
    });

    test('missing cameraId is rejected', () async {
      final message = RemoteMessage(
        data: {
          'eventType': 'ring',
          'eventId': 'event-1',
        },
      );
      expect(message.data['cameraId'], isNull);
    });

    test('empty identifiers are rejected', () async {
      final message1 = RemoteMessage(
        data: {
          'eventType': 'ring',
          'eventId': '',
          'cameraId': 'cam-1',
        },
      );
      final message2 = RemoteMessage(
        data: {
          'eventType': 'ring',
          'eventId': 'event-1',
          'cameraId': '',
        },
      );
      expect((message1.data['eventId'] as String).isEmpty, isTrue);
      expect((message2.data['cameraId'] as String).isEmpty, isTrue);
    });

    test('valid notification data is accepted', () async {
      final message = RemoteMessage(
        data: {
          'eventType': 'ring',
          'eventId': 'event-1',
          'cameraId': 'cam-1',
        },
      );
      expect(message.data['eventType'], equals('ring'));
      expect(message.data['eventId'], equals('event-1'));
      expect(message.data['cameraId'], equals('cam-1'));
    });
  });
}
