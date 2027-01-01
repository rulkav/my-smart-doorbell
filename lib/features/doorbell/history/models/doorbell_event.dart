import 'dart:math';

import 'package:flutter/foundation.dart';

/// The kind of activity that produced a [DoorbellEvent].
///
/// Mirrors the filter tabs of the Aiwit app: a doorbell press, a motion
/// (PIR) detection, or a live capture session started from the phone.
enum DoorbellEventType {
  ring,
  motion,
  phone;

  /// Returns the type stored under [name], or `null` for unknown values.
  static DoorbellEventType? fromName(String? name) {
    for (final type in values) {
      if (type.name == name) {
        return type;
      }
    }
    return null;
  }

  /// Human-readable label used in the events history UI.
  String get label => switch (this) {
    DoorbellEventType.ring => 'Doorbell',
    DoorbellEventType.motion => 'Motion',
    DoorbellEventType.phone => 'Phone',
  };
}

/// A single locally stored doorbell event: a ring press, a motion
/// detection, or a live capture session.
@immutable
class DoorbellEvent {
  const DoorbellEvent({
    required this.id,
    required this.cameraId,
    required this.cameraName,
    required this.type,
    required this.startedAt,
    this.duration,
    this.videoPath,
    this.thumbnailPath,
  });

  /// Generates a unique event id (timestamp plus random suffix).
  static String newId() {
    final random = Random.secure().nextInt(0xFFFFFF);
    return '${DateTime.now().microsecondsSinceEpoch}-${random.toRadixString(16)}';
  }

  final String id;
  final String cameraId;
  final String cameraName;
  final DoorbellEventType type;
  final DateTime startedAt;

  /// Length of the event; `null` while unknown (e.g. a live session that
  /// has not finished yet).
  final Duration? duration;

  /// Path of the recorded capture file, when the event has one.
  final String? videoPath;
  final String? thumbnailPath;

  DoorbellEvent copyWith({
    String? cameraId,
    String? cameraName,
    DoorbellEventType? type,
    DateTime? startedAt,
    Duration? duration,
    String? videoPath,
    String? thumbnailPath,
  }) {
    return DoorbellEvent(
      id: id,
      cameraId: cameraId ?? this.cameraId,
      cameraName: cameraName ?? this.cameraName,
      type: type ?? this.type,
      startedAt: startedAt ?? this.startedAt,
      duration: duration ?? this.duration,
      videoPath: videoPath ?? this.videoPath,
      thumbnailPath: thumbnailPath ?? this.thumbnailPath,
    );
  }

  /// JSON-compatible representation stored in Hive.
  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'cameraId': cameraId,
      'cameraName': cameraName,
      'type': type.name,
      'startedAt': startedAt.toIso8601String(),
      'durationSeconds': duration?.inSeconds,
      'videoPath': videoPath,
      'thumbnailPath': thumbnailPath,
    };
  }

  factory DoorbellEvent.fromMap(Map<dynamic, dynamic> map) {
    final id = map['id'];
    final rawType = map['type'];
    final type = DoorbellEventType.fromName(rawType is String ? rawType : null);
    final startedAt = map['startedAt'];
    if (id is! String || id.isEmpty) {
      throw const FormatException('Doorbell event is missing its id.');
    }
    if (type == null) {
      throw FormatException('Unknown doorbell event type: ${map['type']}.');
    }
    if (startedAt is! String) {
      throw FormatException('Doorbell event $id has an invalid start time.');
    }
    final durationSeconds = map['durationSeconds'];
    final videoPath = map['videoPath'];
    final thumbnailPath = map['thumbnailPath'];
    return DoorbellEvent(
      id: id,
      cameraId: map['cameraId'] as String? ?? '',
      cameraName: map['cameraName'] as String? ?? '',
      type: type,
      startedAt: DateTime.parse(startedAt),
      duration: durationSeconds is int
          ? Duration(seconds: durationSeconds)
          : null,
      videoPath: videoPath is String && videoPath.isNotEmpty ? videoPath : null,
      thumbnailPath: thumbnailPath is String && thumbnailPath.isNotEmpty
          ? thumbnailPath
          : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DoorbellEvent &&
          other.id == id &&
          other.cameraId == cameraId &&
          other.cameraName == cameraName &&
          other.type == type &&
          other.startedAt == startedAt &&
          other.duration == duration &&
          other.videoPath == videoPath &&
          other.thumbnailPath == thumbnailPath;

  @override
  int get hashCode => Object.hash(
    id,
    cameraId,
    cameraName,
    type,
    startedAt,
    duration,
    videoPath,
    thumbnailPath,
  );

  @override
  String toString() =>
      'DoorbellEvent($id, ${type.name}, camera: $cameraId, at: $startedAt)';
}
