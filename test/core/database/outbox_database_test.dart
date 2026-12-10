import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:smart_recipe_planner/core/database/app_database.dart';
import 'package:smart_recipe_planner/core/errors/app_failure.dart';
import 'package:smart_recipe_planner/core/ownership/owner_context.dart';
import 'package:smart_recipe_planner/core/utils/id_generator.dart';
import 'package:smart_recipe_planner/features/sync/data/drift_outbox_repository.dart';
import 'package:smart_recipe_planner/features/sync/domain/outbox_entry.dart';

class _MutableOwnerProvider implements OwnerContextProvider {
  _MutableOwnerProvider(this._owner);

  OwnerContext? _owner;

  @override
  OwnerContext? get currentOwner => _owner;

  @override
  OwnerContext requireOwner() {
    final owner = _owner;
    if (owner == null) {
      throw const OwnerRequiredFailure();
    }
    return owner;
  }

  @override
  Stream<OwnerContext?> watchOwner() => Stream.value(_owner);

  void setOwner(OwnerContext? owner) {
    _owner = owner;
  }
}

void main() {
  late Directory tempDir;
  late File dbFile;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('srp_outbox_test_');
    dbFile = File(p.join(tempDir.path, 'test.sqlite'));
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test(
    'persists domain write and outbox entry across database reopen',
    () async {
      final ownerA = OwnerContext.authenticated(ownerId: 'user-a');
      final ownerProvider = _MutableOwnerProvider(ownerA);
      final idGen = UuidV4Generator();

      final db1 = AppDatabase(NativeDatabase(dbFile));
      final createdOp = await db1.writeWithOutbox(
        owner: ownerA,
        idGenerator: idGen,
        operation: const NewOutboxOperation(
          aggregateType: 'pantry_lot',
          aggregateId: 'lot-1',
          operationType: OutboxOperationTypes.create,
          payloadJson: '{"qty":2,"unit":"quả"}',
          baseVersion: null,
        ),
        writeDomainData: () async {
          await db1
              .into(db1.syncCursors)
              .insert(
                SyncCursorsCompanion.insert(
                  ownerId: ownerA.ownerId,
                  updatedAtUtc: DateTime.now().toUtc(),
                ),
              );
        },
      );
      await db1.close();

      final db2 = AppDatabase(NativeDatabase(dbFile));
      final outboxRepo = DriftOutboxRepository(
        database: db2,
        ownerContextProvider: ownerProvider,
        idGenerator: idGen,
      );

      final pending = await outboxRepo.listPending();
      expect(pending, hasLength(1));
      expect(pending.first.operationId, createdOp.operationId);
      expect(pending.first.ownerId, 'user-a');
      expect(pending.first.aggregateType, 'pantry_lot');
      expect(pending.first.aggregateId, 'lot-1');
      expect(pending.first.baseVersion, isNull);
      expect(pending.first.status, OutboxStatus.pending);

      final cursors = await db2.select(db2.syncCursors).get();
      expect(cursors, hasLength(1));
      expect(cursors.first.ownerId, 'user-a');

      await db2.close();
    },
  );

  test(
    'isolates outbox entries by owner and blocks dev fixture sync',
    () async {
      final ownerA = OwnerContext.authenticated(ownerId: 'user-a');
      final ownerB = OwnerContext.authenticated(ownerId: 'user-b');
      final devFixture = OwnerContext.devFixture();
      final ownerProvider = _MutableOwnerProvider(ownerA);
      final db = AppDatabase(NativeDatabase.memory());
      final outboxRepo = DriftOutboxRepository(
        database: db,
        ownerContextProvider: ownerProvider,
        idGenerator: UuidV4Generator(),
      );

      final opA = await outboxRepo.enqueue(
        const NewOutboxOperation(
          aggregateType: 'recipe',
          aggregateId: 'recipe-1',
          operationType: OutboxOperationTypes.create,
          payloadJson: '{"name":"Trứng chiên"}',
        ),
      );

      // Owner B cannot read or mutate Owner A's outbox entries.
      ownerProvider.setOwner(ownerB);
      expect(await outboxRepo.listAll(), isEmpty);
      expect(await outboxRepo.findByOperationId(opA.operationId), isNull);
      await expectLater(
        outboxRepo.markStatus(
          operationId: opA.operationId,
          status: OutboxStatus.accepted,
        ),
        throwsA(isA<NotFoundFailure>()),
      );

      // Unauthenticated (null) owner is blocked.
      ownerProvider.setOwner(null);
      expect(() => outboxRepo.listAll(), throwsA(isA<OwnerRequiredFailure>()));

      // Dev fixture can write locally, but is never eligible for cloud sync.
      ownerProvider.setOwner(devFixture);
      await outboxRepo.enqueue(
        const NewOutboxOperation(
          aggregateType: 'pantry_lot',
          aggregateId: 'lot-dev',
          operationType: OutboxOperationTypes.create,
          payloadJson: '{"qty":1}',
        ),
      );
      expect(await outboxRepo.listAll(), hasLength(1));
      expect(await outboxRepo.listSyncEligiblePending(), isEmpty);

      await db.close();
    },
  );

  test('rolls back domain write and outbox entry on transaction error', () async {
    final ownerA = OwnerContext.authenticated(ownerId: 'user-a');
    final db = AppDatabase(NativeDatabase.memory());
    final idGen = UuidV4Generator();

    // Pre-insert an operationId to force a primary key failure on second write.
    await db.insertOutboxOperation(
      owner: ownerA,
      idGenerator: idGen,
      operation: const NewOutboxOperation(
        operationId: 'fixed-op-id',
        aggregateType: 'ingredient',
        aggregateId: 'ing-1',
        operationType: OutboxOperationTypes.create,
        payloadJson: '{}',
      ),
    );

    await expectLater(
      db.writeWithOutbox(
        owner: ownerA,
        idGenerator: idGen,
        operation: const NewOutboxOperation(
          operationId: 'fixed-op-id',
          aggregateType: 'ingredient',
          aggregateId: 'ing-2',
          operationType: OutboxOperationTypes.create,
          payloadJson: '{}',
        ),
        writeDomainData: () async {
          await db
              .into(db.syncCursors)
              .insert(
                SyncCursorsCompanion.insert(
                  ownerId: ownerA.ownerId,
                  updatedAtUtc: DateTime.now().toUtc(),
                ),
              );
        },
      ),
      throwsA(anything),
    );

    // Domain write (syncCursors) must be rolled back along with the failed outbox insert.
    expect(await db.select(db.syncCursors).get(), isEmpty);
    expect(await db.select(db.syncOutboxEntries).get(), hasLength(1));

    await db.close();
  });

  test('supports all outbox lifecycle states and dependency links', () async {
    final ownerA = OwnerContext.authenticated(ownerId: 'user-a');
    final ownerProvider = _MutableOwnerProvider(ownerA);
    final db = AppDatabase(NativeDatabase.memory());
    final outboxRepo = DriftOutboxRepository(
      database: db,
      ownerContextProvider: ownerProvider,
      idGenerator: UuidV4Generator(),
    );

    final parent = await outboxRepo.enqueue(
      const NewOutboxOperation(
        aggregateType: 'meal_entry',
        aggregateId: 'meal-1',
        operationType: OutboxOperationTypes.create,
        payloadJson: '{}',
      ),
    );
    final child = await outboxRepo.enqueue(
      NewOutboxOperation(
        aggregateType: 'cooking_event',
        aggregateId: 'cook-1',
        operationType: OutboxOperationTypes.cookConfirm,
        payloadJson: '{"used":3}',
        baseVersion: 1,
        dependsOnOperationId: parent.operationId,
      ),
    );

    expect(child.dependsOnOperationId, parent.operationId);
    expect(child.baseVersion, 1);

    await outboxRepo.markStatus(
      operationId: parent.operationId,
      status: OutboxStatus.unknownResult,
      errorCode: 'timeout',
      retryCount: 1,
    );
    await outboxRepo.markStatus(
      operationId: child.operationId,
      status: OutboxStatus.rejected,
      errorCode: 'insufficient_stock',
      errorMessage: 'Không đủ trứng trong kho',
    );

    final updatedParent = await outboxRepo.findByOperationId(
      parent.operationId,
    );
    final updatedChild = await outboxRepo.findByOperationId(child.operationId);
    expect(updatedParent?.status, OutboxStatus.unknownResult);
    expect(updatedParent?.retryCount, 1);
    expect(updatedChild?.status, OutboxStatus.rejected);
    expect(updatedChild?.errorCode, 'insufficient_stock');

    await outboxRepo.markStatus(
      operationId: child.operationId,
      status: OutboxStatus.resolved,
    );
    expect(
      (await outboxRepo.findByOperationId(child.operationId))?.status,
      OutboxStatus.resolved,
    );

    await db.close();
  });
}
