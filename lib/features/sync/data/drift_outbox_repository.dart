import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/errors/app_failure.dart';
import '../../../core/ownership/owner_context.dart';
import '../../../core/ownership/owner_context_notifier.dart';
import '../../../core/utils/id_generator.dart';
import '../domain/outbox_entry.dart';
import '../domain/outbox_repository.dart';

/// Drift-backed [OutboxRepository] enforcing strict per-owner isolation.
class DriftOutboxRepository implements OutboxRepository {
  DriftOutboxRepository({
    required AppDatabase database,
    required this._ownerContextProvider,
    required this._idGenerator,
  }) : _db = database;

  final AppDatabase _db;
  final OwnerContextProvider _ownerContextProvider;
  final IdGenerator _idGenerator;

  @override
  Future<OutboxEntry> enqueue(NewOutboxOperation operation) {
    final owner = _ownerContextProvider.requireOwner();
    return _db.insertOutboxOperation(
      owner: owner,
      idGenerator: _idGenerator,
      operation: operation,
    );
  }

  @override
  Future<List<OutboxEntry>> listPending() {
    return listAll(status: OutboxStatus.pending);
  }

  /// Returns pending operations eligible for cloud push.
  ///
  /// Development fixture owners are isolated locally and never synced.
  Future<List<OutboxEntry>> listSyncEligiblePending() async {
    final owner = _ownerContextProvider.requireOwner();
    if (!owner.isSyncEligible) {
      return const [];
    }
    return listPending();
  }

  @override
  Future<List<OutboxEntry>> listAll({OutboxStatus? status}) async {
    final owner = _ownerContextProvider.requireOwner();
    final query = _db.select(_db.syncOutboxEntries)
      ..where((tbl) {
        final ownerFilter = tbl.ownerId.equals(owner.ownerId);
        if (status == null) {
          return ownerFilter;
        }
        return ownerFilter & tbl.status.equals(status.name);
      })
      ..orderBy([(tbl) => OrderingTerm.asc(tbl.createdAtUtc)]);

    final rows = await query.get();
    return rows.map(_mapRow).toList(growable: false);
  }

  @override
  Future<OutboxEntry?> findByOperationId(String operationId) async {
    final owner = _ownerContextProvider.requireOwner();
    final query = _db.select(_db.syncOutboxEntries)
      ..where(
        (tbl) =>
            tbl.ownerId.equals(owner.ownerId) &
            tbl.operationId.equals(operationId),
      );
    final row = await query.getSingleOrNull();
    return row == null ? null : _mapRow(row);
  }

  @override
  Future<void> markStatus({
    required String operationId,
    required OutboxStatus status,
    String? errorCode,
    String? errorMessage,
    int? retryCount,
  }) async {
    final owner = _ownerContextProvider.requireOwner();
    final updatedCount =
        await (_db.update(_db.syncOutboxEntries)..where(
              (tbl) =>
                  tbl.ownerId.equals(owner.ownerId) &
                  tbl.operationId.equals(operationId),
            ))
            .write(
              SyncOutboxEntriesCompanion(
                status: Value(status.name),
                errorCode: Value(errorCode),
                errorMessage: Value(errorMessage),
                retryCount: retryCount == null
                    ? const Value.absent()
                    : Value(retryCount),
                updatedAtUtc: Value(DateTime.now().toUtc()),
              ),
            );

    if (updatedCount == 0) {
      throw NotFoundFailure(
        'Không tìm thấy thao tác outbox $operationId cho tài khoản hiện tại.',
        code: 'outbox_not_found',
      );
    }
  }

  @override
  Stream<List<OutboxEntry>> watchAll() {
    final owner = _ownerContextProvider.requireOwner();
    final query = _db.select(_db.syncOutboxEntries)
      ..where((tbl) => tbl.ownerId.equals(owner.ownerId))
      ..orderBy([(tbl) => OrderingTerm.asc(tbl.createdAtUtc)]);
    return query.watch().map((rows) => rows.map(_mapRow).toList());
  }

  OutboxEntry _mapRow(SyncOutboxEntry row) {
    return OutboxEntry(
      operationId: row.operationId,
      ownerId: row.ownerId,
      aggregateType: row.aggregateType,
      aggregateId: row.aggregateId,
      operationType: row.operationType,
      payloadVersion: row.payloadVersion,
      payloadJson: row.payloadJson,
      baseVersion: row.baseVersion,
      dependsOnOperationId: row.dependsOnOperationId,
      status: OutboxStatus.values.byName(row.status),
      retryCount: row.retryCount,
      errorCode: row.errorCode,
      errorMessage: row.errorMessage,
      createdAtUtc: row.createdAtUtc,
      updatedAtUtc: row.updatedAtUtc,
    );
  }
}

final outboxRepositoryProvider = Provider<OutboxRepository>((ref) {
  return DriftOutboxRepository(
    database: ref.watch(appDatabaseProvider),
    ownerContextProvider: ref.watch(ownerContextProvider.notifier),
    idGenerator: ref.watch(idGeneratorProvider),
  );
});
