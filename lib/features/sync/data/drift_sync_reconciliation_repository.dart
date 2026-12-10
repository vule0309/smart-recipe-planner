import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/errors/app_failure.dart';
import '../../../core/ownership/owner_context.dart';
import '../../../core/ownership/owner_context_notifier.dart';
import '../../../core/quantity/exact_quantity.dart';
import '../../../core/quantity/measurement_unit.dart';
import '../../../core/time/local_date.dart';
import '../../../core/utils/id_generator.dart';
import '../../meal_plans/domain/cooking_event.dart';
import '../../meal_plans/domain/lot_allocator.dart';
import '../../meal_plans/domain/meal_entry.dart';
import '../../pantry/domain/pantry_lot.dart';
import '../domain/outbox_entry.dart';
import '../domain/sync_conflict.dart';

/// Drift-backed implementation of [SyncReconciliationRepository].
class DriftSyncReconciliationRepository
    implements SyncReconciliationRepository {
  DriftSyncReconciliationRepository({
    required AppDatabase database,
    required this._ownerContextProvider,
    required this._idGenerator,
  }) : _db = database;

  final AppDatabase _db;
  final OwnerContextProvider _ownerContextProvider;
  final IdGenerator _idGenerator;

  @override
  Future<List<SyncConflictItem>> listConflicts() async {
    final owner = _ownerContextProvider.requireOwner();
    final outboxRows =
        await (_db.select(_db.syncOutboxEntries)
              ..where(
                (tbl) =>
                    tbl.ownerId.equals(owner.ownerId) &
                    tbl.status.equals(OutboxStatus.rejected.name),
              )
              ..orderBy([(tbl) => OrderingTerm.desc(tbl.updatedAtUtc)]))
            .get();

    if (outboxRows.isEmpty) {
      return const [];
    }

    final allOutbox = await (_db.select(
      _db.syncOutboxEntries,
    )..where((tbl) => tbl.ownerId.equals(owner.ownerId))).get();
    final lotRows =
        await (_db.select(_db.pantryLots)..where(
              (tbl) =>
                  tbl.ownerId.equals(owner.ownerId) &
                  tbl.isDeleted.equals(false) &
                  tbl.quantityMillis.isBiggerThanValue(0),
            ))
            .get();

    final today = LocalDate.today();
    final activeLots = lotRows
        .map(
          (r) => PantryLot(
            id: r.id,
            ownerId: r.ownerId,
            ingredientId: r.ingredientId,
            quantityMillis: r.quantityMillis,
            unit: MeasurementUnit.fromCode(r.unit),
            expiryDate: r.expiryDateIso == null
                ? null
                : LocalDate.parse(r.expiryDateIso!),
            hasHistory: r.hasHistory,
            version: r.version,
            isDeleted: r.isDeleted,
            createdAtUtc: r.createdAtUtc,
            updatedAtUtc: r.updatedAtUtc,
          ),
        )
        .where(
          (lot) => lot.expiryDate == null || !lot.expiryDate!.isBefore(today),
        )
        .toList(growable: false);

    final items = <SyncConflictItem>[];
    for (final opRow in outboxRows) {
      if (opRow.aggregateType != 'cooking_event') continue;

      final eventRow =
          await (_db.select(_db.cookingEvents)..where(
                (tbl) =>
                    tbl.ownerId.equals(owner.ownerId) &
                    tbl.id.equals(opRow.aggregateId),
              ))
              .getSingleOrNull();

      final payload = jsonDecode(opRow.payloadJson) as Map<String, dynamic>;
      final mealEntryId =
          eventRow?.mealEntryId ?? (payload['mealEntryId'] as String? ?? '');
      final mealRow =
          await (_db.select(_db.mealEntries)..where(
                (tbl) =>
                    tbl.ownerId.equals(owner.ownerId) &
                    tbl.id.equals(mealEntryId),
              ))
              .getSingleOrNull();

      final snapshot = mealRow == null
          ? null
          : MealRecipeSnapshot.fromJsonString(mealRow.snapshotJson);
      final dishName = snapshot?.recipeName ?? 'Món ăn';
      final mealDateIso = mealRow?.mealDateIso ?? '';
      final mealSlot = mealRow == null
          ? MealSlot.lunch
          : MealSlot.values.byName(mealRow.mealSlot);

      final rawUsages = eventRow != null
          ? (jsonDecode(eventRow.actualUsagesJson) as List<dynamic>)
          : (payload['actualUsages'] as List<dynamic>? ?? const []);

      final ingredientStatuses = <SyncConflictIngredientStatus>[];
      for (final raw in rawUsages) {
        final map = raw as Map<String, dynamic>;
        final ingId = map['ingredientId'] as String;
        final displayName = map['displayName'] as String? ?? ingId;
        final reqMillis = (map['quantityMillis'] as num).toInt();
        final unit = MeasurementUnit.fromCode(map['unit'] as String);
        final reqQty = ExactQuantity.fromMillis(reqMillis, unit);

        final matchingLots = activeLots.where(
          (l) => l.ingredientId == ingId && l.unit.isCompatibleWith(unit),
        );
        var availableCanonical = ExactQuantity.fromMillis(
          0,
          unit.canonicalUnit,
        );
        for (final lot in matchingLots) {
          availableCanonical =
              availableCanonical + lot.quantity.convertTo(unit.canonicalUnit);
        }
        final availableInReqUnit = availableCanonical.convertTo(unit);

        ingredientStatuses.add(
          SyncConflictIngredientStatus(
            ingredientId: ingId,
            displayName: displayName,
            requestedQuantity: reqQty,
            availableQuantity: availableInReqUnit,
            isSufficient: availableInReqUnit.millis >= reqQty.millis,
          ),
        );
      }

      final hasDependentOps = allOutbox.any(
        (other) =>
            other.dependsOnOperationId == opRow.operationId &&
            other.status != OutboxStatus.resolved.name,
      );

      items.add(
        SyncConflictItem(
          rejectedOperation: _mapOutboxRow(opRow),
          mealEntryId: mealEntryId,
          dishName: dishName,
          mealDateIso: mealDateIso,
          mealSlot: mealSlot,
          ingredients: ingredientStatuses,
          hasDependentOperations: hasDependentOps,
          cookingEvent: eventRow == null
              ? null
              : CookingEvent(
                  id: eventRow.id,
                  ownerId: eventRow.ownerId,
                  mealEntryId: eventRow.mealEntryId,
                  status: CookingEventStatus.values.byName(eventRow.status),
                  actualUsagesJson: eventRow.actualUsagesJson,
                  createdAtUtc: eventRow.createdAtUtc,
                  updatedAtUtc: eventRow.updatedAtUtc,
                ),
        ),
      );
    }

    return items;
  }

  @override
  Stream<List<SyncConflictItem>> watchConflicts() {
    final owner = _ownerContextProvider.requireOwner();
    return (_db.select(_db.syncOutboxEntries)
          ..where((tbl) => tbl.ownerId.equals(owner.ownerId)))
        .watch()
        .asyncMap((_) => listConflicts());
  }

  @override
  Future<void> cancelRejectedCooking(String rejectedOperationId) async {
    final owner = _ownerContextProvider.requireOwner();
    final now = DateTime.now().toUtc();

    await _db.runInTransaction(() async {
      final opRow =
          await (_db.select(_db.syncOutboxEntries)..where(
                (tbl) =>
                    tbl.ownerId.equals(owner.ownerId) &
                    tbl.operationId.equals(rejectedOperationId),
              ))
              .getSingleOrNull();
      if (opRow == null) {
        throw NotFoundFailure(
          'Không tìm thấy thao tác xung đột $rejectedOperationId.',
          code: 'outbox_not_found',
        );
      }

      // Mark rejected op and any dependent offline ops (e.g. cook_undo) resolved.
      await (_db.update(_db.syncOutboxEntries)..where(
            (tbl) =>
                tbl.ownerId.equals(owner.ownerId) &
                (tbl.operationId.equals(rejectedOperationId) |
                    tbl.dependsOnOperationId.equals(rejectedOperationId)),
          ))
          .write(
            SyncOutboxEntriesCompanion(
              status: Value(OutboxStatus.resolved.name),
              updatedAtUtc: Value(now),
            ),
          );

      if (opRow.aggregateType == 'cooking_event') {
        final eventRow =
            await (_db.select(_db.cookingEvents)..where(
                  (tbl) =>
                      tbl.ownerId.equals(owner.ownerId) &
                      tbl.id.equals(opRow.aggregateId),
                ))
                .getSingleOrNull();
        if (eventRow != null) {
          await (_db.update(_db.cookingEvents)..where(
                (tbl) =>
                    tbl.ownerId.equals(owner.ownerId) &
                    tbl.id.equals(eventRow.id),
              ))
              .write(
                CookingEventsCompanion(
                  status: Value(CookingEventStatus.cancelled.name),
                  updatedAtUtc: Value(now),
                ),
              );

          final otherConfirmed =
              await (_db.select(_db.cookingEvents)..where(
                    (tbl) =>
                        tbl.ownerId.equals(owner.ownerId) &
                        tbl.mealEntryId.equals(eventRow.mealEntryId) &
                        tbl.status.equals(CookingEventStatus.confirmed.name) &
                        tbl.id.isNotValue(eventRow.id),
                  ))
                  .get();

          final nextStatus = otherConfirmed.isNotEmpty
              ? MealCookingStatus.cooked.name
              : MealCookingStatus.planned.name;

          await (_db.update(_db.mealEntries)..where(
                (tbl) =>
                    tbl.ownerId.equals(owner.ownerId) &
                    tbl.id.equals(eventRow.mealEntryId),
              ))
              .write(
                MealEntriesCompanion(
                  cookingStatus: Value(nextStatus),
                  updatedAtUtc: Value(now),
                ),
              );
        }
      }
    });
  }

  @override
  Future<CookingEvent> resubmitRejectedCooking({
    required String rejectedOperationId,
    required List<ActualIngredientUsage> adjustedUsages,
    LocalDate? today,
    String? newOperationId,
  }) async {
    final owner = _ownerContextProvider.requireOwner();
    if (adjustedUsages.isEmpty ||
        adjustedUsages.any((u) => u.quantity.millis <= 0)) {
      throw const ValidationFailure(
        'Lượng nguyên liệu điều chỉnh phải lớn hơn 0.',
      );
    }

    final checkDate = today ?? LocalDate.today();
    final nextEventId = newOperationId ?? _idGenerator.nextId();
    const allocator = LotAllocator();

    return _db.runInTransaction(() async {
      final opRow =
          await (_db.select(_db.syncOutboxEntries)..where(
                (tbl) =>
                    tbl.ownerId.equals(owner.ownerId) &
                    tbl.operationId.equals(rejectedOperationId),
              ))
              .getSingleOrNull();
      if (opRow == null) {
        throw NotFoundFailure(
          'Không tìm thấy thao tác xung đột $rejectedOperationId.',
          code: 'outbox_not_found',
        );
      }

      final oldEventRow =
          await (_db.select(_db.cookingEvents)..where(
                (tbl) =>
                    tbl.ownerId.equals(owner.ownerId) &
                    tbl.id.equals(opRow.aggregateId),
              ))
              .getSingleOrNull();
      if (oldEventRow == null) {
        throw NotFoundFailure(
          'Không tìm thấy lịch sử nấu cần đối soát.',
          code: 'cooking_event_not_found',
        );
      }

      final lotRows =
          await (_db.select(_db.pantryLots)..where(
                (tbl) =>
                    tbl.ownerId.equals(owner.ownerId) &
                    tbl.isDeleted.equals(false) &
                    tbl.quantityMillis.isBiggerThanValue(0),
              ))
              .get();

      var workingLots = lotRows
          .map(
            (r) => PantryLot(
              id: r.id,
              ownerId: r.ownerId,
              ingredientId: r.ingredientId,
              quantityMillis: r.quantityMillis,
              unit: MeasurementUnit.fromCode(r.unit),
              expiryDate: r.expiryDateIso == null
                  ? null
                  : LocalDate.parse(r.expiryDateIso!),
              hasHistory: r.hasHistory,
              version: r.version,
              isDeleted: r.isDeleted,
              createdAtUtc: r.createdAtUtc,
              updatedAtUtc: r.updatedAtUtc,
            ),
          )
          .toList();

      final allAllocations = <LotAllocation>[];
      for (final usage in adjustedUsages) {
        final allocations = allocator.allocate(
          ingredientId: usage.ingredientId,
          displayName: usage.displayName,
          requiredQuantity: usage.quantity,
          allLots: workingLots,
          today: checkDate,
        );
        allAllocations.addAll(allocations);
        for (final alloc in allocations) {
          workingLots = [
            for (final lot in workingLots)
              if (lot.id == alloc.lot.id)
                PantryLot(
                  id: lot.id,
                  ownerId: lot.ownerId,
                  ingredientId: lot.ingredientId,
                  quantityMillis: alloc.remaining.millis,
                  unit: alloc.remaining.unit,
                  expiryDate: lot.expiryDate,
                  hasHistory: true,
                  version: lot.version,
                  isDeleted: lot.isDeleted,
                  createdAtUtc: lot.createdAtUtc,
                  updatedAtUtc: lot.updatedAtUtc,
                )
              else
                lot,
          ];
        }
      }

      final now = DateTime.now().toUtc();
      final actualUsagesJson = jsonEncode(
        adjustedUsages.map((u) => u.toJson()).toList(growable: false),
      );

      // If any allocated pantry lot has a pending/unknownResult pantry_lot outbox
      // op (e.g. user just topped up stock offline), make this cook_confirm depend
      // on it so the stock update is accepted by the server first.
      final allocatedLotIds = allAllocations.map((a) => a.lot.id).toSet();
      final pendingLotOps =
          await (_db.select(_db.syncOutboxEntries)
                ..where(
                  (tbl) =>
                      tbl.ownerId.equals(owner.ownerId) &
                      tbl.aggregateType.equals('pantry_lot') &
                      tbl.aggregateId.isIn(allocatedLotIds) &
                      tbl.status.isIn([
                        OutboxStatus.pending.name,
                        OutboxStatus.sending.name,
                        OutboxStatus.unknownResult.name,
                      ]),
                )
                ..orderBy([(tbl) => OrderingTerm.desc(tbl.createdAtUtc)]))
              .get();
      final dependsOnLotOpId = pendingLotOps.isEmpty
          ? null
          : pendingLotOps.first.operationId;

      // Resolve old rejected op & dependent ops, and mark old audit event cancelled.
      await (_db.update(_db.syncOutboxEntries)..where(
            (tbl) =>
                tbl.ownerId.equals(owner.ownerId) &
                (tbl.operationId.equals(rejectedOperationId) |
                    tbl.dependsOnOperationId.equals(rejectedOperationId)),
          ))
          .write(
            SyncOutboxEntriesCompanion(
              status: Value(OutboxStatus.resolved.name),
              updatedAtUtc: Value(now),
            ),
          );

      await (_db.update(_db.cookingEvents)..where(
            (tbl) =>
                tbl.ownerId.equals(owner.ownerId) &
                tbl.id.equals(oldEventRow.id),
          ))
          .write(
            CookingEventsCompanion(
              status: Value(CookingEventStatus.cancelled.name),
              updatedAtUtc: Value(now),
            ),
          );

      // Create new CookingEvent, StockMovements, PantryLot updates, MealEntry update, and Outbox.
      await _db
          .into(_db.cookingEvents)
          .insert(
            CookingEventsCompanion.insert(
              id: nextEventId,
              ownerId: owner.ownerId,
              mealEntryId: oldEventRow.mealEntryId,
              status: CookingEventStatus.confirmed.name,
              actualUsagesJson: actualUsagesJson,
              createdAtUtc: now,
              updatedAtUtc: now,
            ),
          );

      for (final alloc in allAllocations) {
        await (_db.update(_db.pantryLots)..where(
              (tbl) =>
                  tbl.ownerId.equals(owner.ownerId) &
                  tbl.id.equals(alloc.lot.id),
            ))
            .write(
              PantryLotsCompanion(
                quantityMillis: Value(alloc.remaining.millis),
                unit: Value(alloc.remaining.unit.code),
                hasHistory: const Value(true),
                updatedAtUtc: Value(now),
              ),
            );

        await _db
            .into(_db.stockMovements)
            .insert(
              StockMovementsCompanion.insert(
                id: _idGenerator.nextId(),
                ownerId: owner.ownerId,
                cookingEventId: nextEventId,
                pantryLotId: alloc.lot.id,
                ingredientId: alloc.lot.ingredientId,
                deltaMillis: -alloc.deducted.millis,
                unit: alloc.deducted.unit.code,
                createdAtUtc: now,
              ),
            );
      }

      await (_db.update(_db.mealEntries)..where(
            (tbl) =>
                tbl.ownerId.equals(owner.ownerId) &
                tbl.id.equals(oldEventRow.mealEntryId),
          ))
          .write(
            MealEntriesCompanion(
              cookingStatus: Value(MealCookingStatus.cooked.name),
              updatedAtUtc: Value(now),
            ),
          );

      await _db.insertOutboxOperation(
        owner: owner,
        idGenerator: _idGenerator,
        nowUtc: now,
        operation: NewOutboxOperation(
          operationId: nextEventId,
          aggregateType: 'cooking_event',
          aggregateId: nextEventId,
          operationType: OutboxOperationTypes.cookConfirm,
          dependsOnOperationId: dependsOnLotOpId,
          payloadJson: jsonEncode({
            'cookingEventId': nextEventId,
            'mealEntryId': oldEventRow.mealEntryId,
            'previousRejectedOperationId': rejectedOperationId,
            'actualUsages': adjustedUsages
                .map((u) => u.toJson())
                .toList(growable: false),
            'lotAllocations': allAllocations
                .map(
                  (a) => {
                    'pantryLotId': a.lot.id,
                    'ingredientId': a.lot.ingredientId,
                    'deductedMillis': a.deducted.millis,
                    'unit': a.deducted.unit.code,
                  },
                )
                .toList(growable: false),
          }),
        ),
      );

      return CookingEvent(
        id: nextEventId,
        ownerId: owner.ownerId,
        mealEntryId: oldEventRow.mealEntryId,
        status: CookingEventStatus.confirmed,
        actualUsagesJson: actualUsagesJson,
        createdAtUtc: now,
        updatedAtUtc: now,
      );
    });
  }

  OutboxEntry _mapOutboxRow(SyncOutboxEntry row) {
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

final syncReconciliationRepositoryProvider =
    Provider<SyncReconciliationRepository>((ref) {
      return DriftSyncReconciliationRepository(
        database: ref.watch(appDatabaseProvider),
        ownerContextProvider: ref.watch(ownerContextProvider.notifier),
        idGenerator: ref.watch(idGeneratorProvider),
      );
    });

final syncConflictsProvider = StreamProvider<List<SyncConflictItem>>((ref) {
  final owner = ref.watch(ownerContextProvider);
  if (owner == null) {
    return Stream.value(const []);
  }
  return ref.watch(syncReconciliationRepositoryProvider).watchConflicts();
});
