import 'package:flutter_test/flutter_test.dart';
import 'package:my_smart_door_bell/features/doorbell/settings/models/detection_zone.dart';

void main() {
  test('Aiwit 24 by 18 zone uses MSB first hex cells', () {
    final cells = List<bool>.filled(DetectionZone.cellCount, false);
    cells[0] = true;
    cells[3] = true;
    cells[DetectionZone.cellCount - 1] = true;
    final zone = DetectionZone(enabled: true, cells: cells);
    final range = zone.toRange();

    expect(range['width'], 24);
    expect(range['height'], 18);
    expect((range['list'] as String).length, 108);
    expect((range['list'] as String).substring(0, 1), '9');
    expect((range['list'] as String).substring(107), '1');
    expect(DetectionZone.fromRange(range).cells, cells);
  });

  test('empty zone is disabled and malformed camera grids are rejected', () {
    final empty = DetectionZone(
      enabled: true,
      cells: List<bool>.filled(DetectionZone.cellCount, false),
    );
    expect(empty.toRange()['enable'], 0);
    expect(
      () => DetectionZone.fromRange({
        'enable': 1,
        'width': 24,
        'height': 18,
        'list': 'FF',
      }),
      throwsFormatException,
    );
  });
}
