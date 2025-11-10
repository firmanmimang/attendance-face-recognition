import 'package:hive/hive.dart';

part 'person.g.dart';

/// Hive-stored representation of a registered person.
@HiveType(typeId: 0)
class Person extends HiveObject {
  Person({required this.name, required this.username});

  @HiveField(0)
  final String name;

  @HiveField(1)
  final String username;
}
