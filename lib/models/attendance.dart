import 'package:hive/hive.dart';

part 'attendance.g.dart';

/// Hive-stored record of a person's attendance event.
@HiveType(typeId: 1)
class Attendance extends HiveObject {
  Attendance({
    required this.username,
    required this.timestamp,
    this.isPresent = true,
    this.isSynced = false,
  });

  @HiveField(0)
  final String username;

  @HiveField(1)
  final DateTime timestamp;

  @HiveField(2)
  final bool isPresent;

  @HiveField(3)
  final bool isSynced;
}
