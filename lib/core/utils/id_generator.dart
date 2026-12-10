import 'package:uuid/uuid.dart';

/// Pure-Dart UUID generator abstraction for stable operation and entity IDs.
abstract interface class IdGenerator {
  String nextId();
}

class UuidV4Generator implements IdGenerator {
  UuidV4Generator([Uuid? uuid]) : _uuid = uuid ?? const Uuid();

  final Uuid _uuid;

  @override
  String nextId() => _uuid.v4();
}
