/// Aiwit's grid based human detection area, in row major order.
class DetectionZone {
  DetectionZone({required this.enabled, required List<bool> cells})
    : cells = List<bool>.unmodifiable(cells) {
    if (cells.length != cellCount) {
      throw const FormatException('Detection area must contain 24 × 18 cells.');
    }
  }

  static const width = 24;
  static const height = 18;
  static const cellCount = width * height;
  static const hexLength = cellCount ~/ 4;

  final bool enabled;
  final List<bool> cells;

  factory DetectionZone.fromRange(Object? raw) {
    if (raw is! Map) {
      throw const FormatException(
        'Camera did not return a grid detection area.',
      );
    }
    final range = Map<String, dynamic>.from(raw);
    if (range['width'] != width || range['height'] != height) {
      throw const FormatException('Unsupported detection grid dimensions.');
    }
    final encoded = range['list'];
    if (encoded is! String ||
        encoded.length != hexLength ||
        !RegExp(r'^[0-9a-fA-F]+$').hasMatch(encoded)) {
      throw const FormatException('Invalid detection grid encoding.');
    }
    final cells = <bool>[];
    for (final digit in encoded.split('')) {
      final nibble = int.parse(digit, radix: 16);
      for (var bit = 3; bit >= 0; bit--) {
        cells.add((nibble & (1 << bit)) != 0);
      }
    }
    return DetectionZone(enabled: range['enable'] == 1, cells: cells);
  }

  Map<String, Object> toRange() {
    final encoded = StringBuffer();
    for (var index = 0; index < cellCount; index += 4) {
      var nibble = 0;
      for (var bit = 0; bit < 4; bit++) {
        if (cells[index + bit]) {
          nibble |= 1 << (3 - bit);
        }
      }
      encoded.write(nibble.toRadixString(16).toUpperCase());
    }
    return {
      'enable': enabled && cells.any((cell) => cell) ? 1 : 0,
      'list': encoded.toString(),
      'width': width,
      'height': height,
    };
  }

  DetectionZone withCell(int index, bool active) {
    final updated = List<bool>.from(cells);
    updated[index] = active;
    return DetectionZone(enabled: enabled, cells: updated);
  }

  DetectionZone copyWith({bool? enabled, List<bool>? cells}) => DetectionZone(
    enabled: enabled ?? this.enabled,
    cells: cells ?? this.cells,
  );
}
