/// Aiwit's `battery_level` packs percentage into the low byte and a
/// charging flag into the high byte.
class AiwitBattery {
  const AiwitBattery({required this.percent, required this.isCharging});

  final int percent;
  final bool isCharging;

  static AiwitBattery? fromRaw(Object? value) {
    final raw = switch (value) {
      int number => number,
      String text => int.tryParse(text.trim()),
      _ => null,
    };
    if (raw == null || raw < 0 || raw > 0xffff) {
      return null;
    }
    final percent = raw & 0xff;
    if (percent > 100) {
      return null;
    }
    return AiwitBattery(percent: percent, isCharging: raw >> 8 != 0);
  }
}
