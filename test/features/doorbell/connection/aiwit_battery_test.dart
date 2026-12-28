import 'package:flutter_test/flutter_test.dart';
import 'package:my_smart_door_bell/features/doorbell/connection/models/aiwit_battery.dart';

void main() {
  test('decodes the camera battery value and charging flag', () {
    final charging = AiwitBattery.fromRaw(307);
    expect(charging?.percent, 51);
    expect(charging?.isCharging, isTrue);

    final unplugged = AiwitBattery.fromRaw(51);
    expect(unplugged?.percent, 51);
    expect(unplugged?.isCharging, isFalse);
  });

  test('rejects unknown and invalid battery values', () {
    expect(AiwitBattery.fromRaw(255), isNull);
    expect(AiwitBattery.fromRaw(511), isNull);
    expect(AiwitBattery.fromRaw(101), isNull);
    expect(AiwitBattery.fromRaw(-1), isNull);
    expect(AiwitBattery.fromRaw(null), isNull);
  });
}
