import 'package:drift/drift.dart';

/// Persistent local queue of domain operations awaiting or tracking cloud sync.
class SyncOutboxEntries extends Table {
  TextColumn get operationId => text()();
  TextColumn get ownerId => text()();
  TextColumn get aggregateType => text()();
  TextColumn get aggregateId => text()();
  TextColumn get operationType => text()();
  IntColumn get payloadVersion => integer().withDefault(const Constant(1))();
  TextColumn get payloadJson => text()();
  IntColumn get baseVersion => integer().nullable()();
  TextColumn get dependsOnOperationId => text().nullable()();
  TextColumn get status => text()();
  IntColumn get retryCount => integer().withDefault(const Constant(0))();
  TextColumn get errorCode => text().nullable()();
  TextColumn get errorMessage => text().nullable()();
  DateTimeColumn get createdAtUtc => dateTime()();
  DateTimeColumn get updatedAtUtc => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {operationId};
}

/// Per-owner sync pull cursor persisted across app restarts.
class SyncCursors extends Table {
  TextColumn get ownerId => text()();
  TextColumn get cursorValue => text().nullable()();
  DateTimeColumn get updatedAtUtc => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {ownerId};
}
