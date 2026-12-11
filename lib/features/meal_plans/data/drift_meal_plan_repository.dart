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
import '../../pantry/domain/pantry_lot.dart';
import '../../recipes/domain/recipe.dart';
import '../../sync/domain/outbox_entry.dart';
import '../domain/cooking_event.dart';
import '../domain/lot_allocator.dart';
import '../domain/meal_entry.dart';
import '../domain/meal_plan_repository.dart';

/// Drift-backed [MealPlanRepository] storing recipe snapshots and recording
/// outbox operations atomically per owner.
class DriftMealPlanRepository implements MealPlanRepository {
  DriftMealPlanRepository({
    required AppDatabase database,
    required this._ownerContextProvider,
    required this._idGenerator,
  }) : _db = database;

  final AppDatabase _db;
  final OwnerContextProvider _ownerContextProvider;
  final IdGenerator _idGenerator;

  @override
  Future<List<MealEntry>> listWeek(LocalDate weekStartMonday) async {
    final owner = _ownerContextProvider.requireOwner();
    final rows = await _rangeQuery(
      owner.ownerId,
      weekStartMonday,
      weekStartMonday.addDays(6),
    ).get();
    return rows.map(_mapRow).toList(growable: false);
  }

  @override
  Stream<List<MealEntry>> watchWeek(LocalDate weekStartMonday) {
    return watchRange(weekStartMonday, weekStartMonday.addDays(6));
  }

  @override
  Stream<List<MealEntry>> watchRange(
    LocalDate startInclusive,
    LocalDate endInclusive,
  ) {
    final owner = _ownerContextProvider.requireOwner();
    return _rangeQuery(
      owner.ownerId,
      startInclusive,
      endInclusive,
    ).watch().map((rows) => rows.map(_mapRow).toList(growable: false));
  }

  @override
  Future<MealEntry?> findById(String entryId) async {
    final owner = _ownerContextProvider.requireOwner();
    final row = await _findRow(ownerId: owner.ownerId, entryId: entryId);
    return row == null ? null : _mapRow(row);
  }

  @override
  Future<MealEntry> addMealEntry({
    required LocalDate mealDate,
    required MealSlot mealSlot,
    required Recipe recipe,
    int? plannedServings,
  }) async {
    final owner = _ownerContextProvider.requireOwner();
    final servings = plannedServings ?? recipe.baseServings;
    if (servings <= 0) {
      throw const ValidationFailure('Số khẩu phần phải lớn hơn 0.');
    }

    final id = _idGenerator.nextId();
    final now = DateTime.now().toUtc();
    final snapshot = MealRecipeSnapshot.fromRecipe(recipe);
    final snapshotJson = snapshot.toJsonString();
    final dateIso = mealDate.toIsoString();

    await _db.writeWithOutbox(
      owner: owner,
      idGenerator: _idGenerator,
      nowUtc: now,
      operation: NewOutboxOperation(
        aggregateType: 'meal_entry',
        aggregateId: id,
        operationType: OutboxOperationTypes.create,
        payloadJson: jsonEncode({
          'id': id,
          'mealDateIso': dateIso,
          'mealSlot': mealSlot.name,
          'plannedServings': servings,
          'sourceRecipeId': recipe.id,
          'snapshotJson': snapshotJson,
        }),
      ),
      writeDomainData: () async {
        await _db
            .into(_db.mealEntries)
            .insert(
              MealEntriesCompanion.insert(
                id: id,
                ownerId: owner.ownerId,
                mealDateIso: dateIso,
                mealSlot: mealSlot.name,
                plannedServings: servings,
                sourceRecipeId: Value(recipe.id),
                snapshotJson: snapshotJson,
                cookingStatus: MealCookingStatus.planned.name,
                createdAtUtc: now,
                updatedAtUtc: now,
              ),
            );
      },
    );

    return MealEntry(
      id: id,
      ownerId: owner.ownerId,
      mealDate: mealDate,
      mealSlot: mealSlot,
      plannedServings: servings,
      snapshot: snapshot,
      cookingStatus: MealCookingStatus.planned,
      createdAtUtc: now,
      updatedAtUtc: now,
    );
  }

  @override
  Future<MealEntry> updateServings(String entryId, int plannedServings) async {
    final owner = _ownerContextProvider.requireOwner();
    if (plannedServings <= 0) {
      throw const ValidationFailure('Số khẩu phần phải lớn hơn 0.');
    }

    final existing = await _requireModifiableRow(
      ownerId: owner.ownerId,
      entryId: entryId,
    );
    final now = DateTime.now().toUtc();

    await _db.writeWithOutbox(
      owner: owner,
      idGenerator: _idGenerator,
      nowUtc: now,
      operation: NewOutboxOperation(
        aggregateType: 'meal_entry',
        aggregateId: entryId,
        operationType: OutboxOperationTypes.update,
        baseVersion: existing.version,
        payloadJson: jsonEncode({
          'id': entryId,
          'plannedServings': plannedServings,
        }),
      ),
      writeDomainData: () async {
        await (_db.update(_db.mealEntries)..where(
              (tbl) =>
                  tbl.ownerId.equals(owner.ownerId) & tbl.id.equals(entryId),
            ))
            .write(
              MealEntriesCompanion(
                plannedServings: Value(plannedServings),
                updatedAtUtc: Value(now),
              ),
            );
      },
    );

    return _mapRow(existing).copyWithServings(plannedServings, now);
  }

  @override
  Future<MealEntry> replaceRecipe(
    String entryId,
    Recipe newRecipe, {
    int? plannedServings,
  }) async {
    final owner = _ownerContextProvider.requireOwner();
    final existing = await _requireModifiableRow(
      ownerId: owner.ownerId,
      entryId: entryId,
    );
    final servings = plannedServings ?? existing.plannedServings;
    if (servings <= 0) {
      throw const ValidationFailure('Số khẩu phần phải lớn hơn 0.');
    }

    final now = DateTime.now().toUtc();
    final snapshot = MealRecipeSnapshot.fromRecipe(newRecipe);
    final snapshotJson = snapshot.toJsonString();

    await _db.writeWithOutbox(
      owner: owner,
      idGenerator: _idGenerator,
      nowUtc: now,
      operation: NewOutboxOperation(
        aggregateType: 'meal_entry',
        aggregateId: entryId,
        operationType: OutboxOperationTypes.update,
        baseVersion: existing.version,
        payloadJson: jsonEncode({
          'id': entryId,
          'plannedServings': servings,
          'sourceRecipeId': newRecipe.id,
          'snapshotJson': snapshotJson,
        }),
      ),
      writeDomainData: () async {
        await (_db.update(_db.mealEntries)..where(
              (tbl) =>
                  tbl.ownerId.equals(owner.ownerId) & tbl.id.equals(entryId),
            ))
            .write(
              MealEntriesCompanion(
                plannedServings: Value(servings),
                sourceRecipeId: Value(newRecipe.id),
                snapshotJson: Value(snapshotJson),
                updatedAtUtc: Value(now),
              ),
            );
      },
    );

    return MealEntry(
      id: existing.id,
      ownerId: existing.ownerId,
      mealDate: LocalDate.parse(existing.mealDateIso),
      mealSlot: MealSlot.values.byName(existing.mealSlot),
      plannedServings: servings,
      snapshot: snapshot,
      cookingStatus: MealCookingStatus.values.byName(existing.cookingStatus),
      version: existing.version,
      createdAtUtc: existing.createdAtUtc,
      updatedAtUtc: now,
    );
  }

  @override
  Future<void> removeMealEntry(String entryId) async {
    final owner = _ownerContextProvider.requireOwner();
    final existing = await _requireModifiableRow(
      ownerId: owner.ownerId,
      entryId: entryId,
    );
    final now = DateTime.now().toUtc();

    await _db.writeWithOutbox(
      owner: owner,
      idGenerator: _idGenerator,
      nowUtc: now,
      operation: NewOutboxOperation(
        aggregateType: 'meal_entry',
        aggregateId: entryId,
        operationType: OutboxOperationTypes.softDelete,
        baseVersion: existing.version,
        payloadJson: jsonEncode({'id': entryId, 'isDeleted': true}),
      ),
      writeDomainData: () async {
        await (_db.update(_db.mealEntries)..where(
              (tbl) =>
                  tbl.ownerId.equals(owner.ownerId) & tbl.id.equals(entryId),
            ))
            .write(
              MealEntriesCompanion(
                isDeleted: const Value(true),
                updatedAtUtc: Value(now),
              ),
            );
      },
    );
  }

  @override
  Future<CookingEvent> confirmCooked({
    required String entryId,
    required List<ActualIngredientUsage> actualUsages,
    LocalDate? today,
    String? operationId,
  }) async {
    final owner = _ownerContextProvider.requireOwner();
    final checkDate = today ?? LocalDate.today();
    final eventId = operationId ?? _idGenerator.nextId();
    const allocator = LotAllocator();

    return _db.runInTransaction(() async {
      final entryRow = await _findRow(ownerId: owner.ownerId, entryId: entryId);
      if (entryRow == null) {
        throw NotFoundFailure(
          'Không tìm thấy món trong thực đơn ($entryId).',
          code: 'meal_entry_not_found',
        );
      }
      if (entryRow.cookingStatus != MealCookingStatus.planned.name) {
        throw const ConflictFailure(
          'Món này đã được ghi nhận nấu hoặc đang chờ xử lý.',
          code: 'already_cooked',
        );
      }

      final existingEvent =
          await (_db.select(_db.cookingEvents)..where(
                (tbl) =>
                    tbl.ownerId.equals(owner.ownerId) & tbl.id.equals(eventId),
              ))
              .getSingleOrNull();
      if (existingEvent != null) {
        throw const ConflictFailure(
          'Thao tác xác nhận đã nấu này đã được ghi nhận trước đó.',
          code: 'duplicate_operation',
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
      for (final usage in actualUsages) {
        final allocations = allocator.allocate(
          ingredientId: usage.ingredientId,
          displayName: usage.displayName,
          requiredQuantity: usage.quantity,
          allLots: workingLots,
          today: checkDate,
        );
        allAllocations.addAll(allocations);
        // Reflect deducted quantities in workingLots so subsequent usages
        // referencing the same ingredient cannot over-allocate.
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
        actualUsages.map((u) => u.toJson()).toList(growable: false),
      );

      await _db
          .into(_db.cookingEvents)
          .insert(
            CookingEventsCompanion.insert(
              id: eventId,
              ownerId: owner.ownerId,
              mealEntryId: entryId,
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
                cookingEventId: eventId,
                pantryLotId: alloc.lot.id,
                ingredientId: alloc.lot.ingredientId,
                deltaMillis: -alloc.deducted.millis,
                unit: alloc.deducted.unit.code,
                createdAtUtc: now,
              ),
            );
      }

      await (_db.update(_db.mealEntries)..where(
            (tbl) => tbl.ownerId.equals(owner.ownerId) & tbl.id.equals(entryId),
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
          operationId: eventId,
          aggregateType: 'cooking_event',
          aggregateId: eventId,
          operationType: OutboxOperationTypes.cookConfirm,
          baseVersion: entryRow.version,
          payloadJson: jsonEncode({
            'cookingEventId': eventId,
            'mealEntryId': entryId,
            'actualUsages': actualUsages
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
        id: eventId,
        ownerId: owner.ownerId,
        mealEntryId: entryId,
        status: CookingEventStatus.confirmed,
        actualUsagesJson: actualUsagesJson,
        createdAtUtc: now,
        updatedAtUtc: now,
      );
    });
  }

  @override
  Future<CookingEvent> undoCooked(String entryId, {String? operationId}) async {
    final owner = _ownerContextProvider.requireOwner();
    final undoOpId = operationId ?? _idGenerator.nextId();

    return _db.runInTransaction(() async {
      final entryRow = await _findRow(ownerId: owner.ownerId, entryId: entryId);
      if (entryRow == null) {
        throw NotFoundFailure(
          'Không tìm thấy món trong thực đơn ($entryId).',
          code: 'meal_entry_not_found',
        );
      }
      if (entryRow.cookingStatus != MealCookingStatus.cooked.name) {
        throw const ConflictFailure(
          'Món này chưa được ghi nhận nấu hoặc đã được hoàn tác trước đó.',
          code: 'not_cooked',
        );
      }

      final eventRow =
          await (_db.select(_db.cookingEvents)
                ..where(
                  (tbl) =>
                      tbl.ownerId.equals(owner.ownerId) &
                      tbl.mealEntryId.equals(entryId) &
                      tbl.status.equals(CookingEventStatus.confirmed.name),
                )
                ..orderBy([(tbl) => OrderingTerm.desc(tbl.createdAtUtc)])
                ..limit(1))
              .getSingleOrNull();
      if (eventRow == null) {
        throw NotFoundFailure(
          'Không tìm thấy lịch sử nấu đang hoạt động cho món $entryId.',
          code: 'cooking_event_not_found',
        );
      }

      final movements =
          await (_db.select(_db.stockMovements)..where(
                (tbl) =>
                    tbl.ownerId.equals(owner.ownerId) &
                    tbl.cookingEventId.equals(eventRow.id),
              ))
              .get();

      final existingReversals = movements
          .map((m) => m.reversedMovementId)
          .whereType<String>()
          .toSet();
      final deductions = movements
          .where((m) => m.deltaMillis < 0)
          .toList(growable: false);

      final now = DateTime.now().toUtc();
      final restoredLots = <Map<String, dynamic>>[];

      for (final deduction in deductions) {
        if (existingReversals.contains(deduction.id)) {
          throw const ConflictFailure(
            'Giao dịch trừ kho này đã được hoàn tác trước đó.',
            code: 'already_undone',
          );
        }

        final lotRow =
            await (_db.select(_db.pantryLots)..where(
                  (tbl) =>
                      tbl.ownerId.equals(owner.ownerId) &
                      tbl.id.equals(deduction.pantryLotId),
                ))
                .getSingleOrNull();
        if (lotRow == null) {
          throw NotFoundFailure(
            'Không tìm thấy lô nguyên liệu gốc (${deduction.pantryLotId}) để hoàn tác.',
            code: 'lot_not_found',
          );
        }

        final restoreAmount = -deduction.deltaMillis;
        final lotUnit = MeasurementUnit.fromCode(lotRow.unit);
        final remaining = ExactQuantity.fromMillis(
          lotRow.quantityMillis,
          lotUnit,
        );
        final restored = ExactQuantity.fromMillis(
          restoreAmount,
          MeasurementUnit.fromCode(deduction.unit),
        );
        final total = remaining.convertTo(lotUnit.canonicalUnit) + restored;
        final newBalance = total.inPreferredUnit(lotUnit);
        await (_db.update(_db.pantryLots)..where(
              (tbl) =>
                  tbl.ownerId.equals(owner.ownerId) & tbl.id.equals(lotRow.id),
            ))
            .write(
              PantryLotsCompanion(
                quantityMillis: Value(newBalance.millis),
                unit: Value(newBalance.unit.code),
                isDeleted: const Value(false),
                updatedAtUtc: Value(now),
              ),
            );

        await _db
            .into(_db.stockMovements)
            .insert(
              StockMovementsCompanion.insert(
                id: _idGenerator.nextId(),
                ownerId: owner.ownerId,
                cookingEventId: eventRow.id,
                pantryLotId: lotRow.id,
                ingredientId: deduction.ingredientId,
                deltaMillis: restoreAmount,
                unit: deduction.unit,
                reversedMovementId: Value(deduction.id),
                createdAtUtc: now,
              ),
            );

        restoredLots.add({
          'pantryLotId': lotRow.id,
          'ingredientId': deduction.ingredientId,
          'restoredMillis': restoreAmount,
          'unit': deduction.unit,
        });
      }

      await (_db.update(_db.cookingEvents)..where(
            (tbl) =>
                tbl.ownerId.equals(owner.ownerId) & tbl.id.equals(eventRow.id),
          ))
          .write(
            CookingEventsCompanion(
              status: Value(CookingEventStatus.undone.name),
              updatedAtUtc: Value(now),
            ),
          );

      await (_db.update(_db.mealEntries)..where(
            (tbl) => tbl.ownerId.equals(owner.ownerId) & tbl.id.equals(entryId),
          ))
          .write(
            MealEntriesCompanion(
              cookingStatus: Value(MealCookingStatus.planned.name),
              updatedAtUtc: Value(now),
            ),
          );

      await _db.insertOutboxOperation(
        owner: owner,
        idGenerator: _idGenerator,
        nowUtc: now,
        operation: NewOutboxOperation(
          operationId: undoOpId,
          aggregateType: 'cooking_event',
          aggregateId: eventRow.id,
          operationType: OutboxOperationTypes.cookUndo,
          dependsOnOperationId: eventRow.id,
          payloadJson: jsonEncode({
            'cookingEventId': eventRow.id,
            'mealEntryId': entryId,
            'restoredLots': restoredLots,
          }),
        ),
      );

      return CookingEvent(
        id: eventRow.id,
        ownerId: owner.ownerId,
        mealEntryId: entryId,
        status: CookingEventStatus.undone,
        actualUsagesJson: eventRow.actualUsagesJson,
        createdAtUtc: eventRow.createdAtUtc,
        updatedAtUtc: now,
      );
    });
  }

  SimpleSelectStatement<$MealEntriesTable, MealEntryRow> _rangeQuery(
    String ownerId,
    LocalDate startInclusive,
    LocalDate endInclusive,
  ) {
    final startIso = startInclusive.toIsoString();
    final endIso = endInclusive.toIsoString();
    return _db.select(_db.mealEntries)
      ..where(
        (tbl) =>
            tbl.ownerId.equals(ownerId) &
            tbl.isDeleted.equals(false) &
            tbl.mealDateIso.isBiggerOrEqualValue(startIso) &
            tbl.mealDateIso.isSmallerOrEqualValue(endIso),
      )
      ..orderBy([
        (tbl) => OrderingTerm.asc(tbl.mealDateIso),
        (tbl) => OrderingTerm.asc(tbl.createdAtUtc),
      ]);
  }

  Future<MealEntryRow?> _findRow({
    required String ownerId,
    required String entryId,
  }) {
    return (_db.select(_db.mealEntries)..where(
          (tbl) =>
              tbl.ownerId.equals(ownerId) &
              tbl.id.equals(entryId) &
              tbl.isDeleted.equals(false),
        ))
        .getSingleOrNull();
  }

  Future<MealEntryRow> _requireModifiableRow({
    required String ownerId,
    required String entryId,
  }) async {
    final row = await _findRow(ownerId: ownerId, entryId: entryId);
    if (row == null) {
      throw NotFoundFailure(
        'Không tìm thấy món trong thực đơn ($entryId).',
        code: 'meal_entry_not_found',
      );
    }
    if (row.cookingStatus != MealCookingStatus.planned.name) {
      throw const ConflictFailure(
        'Món đã ghi nhận nấu không thể sửa hoặc xóa trực tiếp; hãy hoàn tác trước.',
        code: 'meal_already_cooked',
      );
    }
    return row;
  }

  MealEntry _mapRow(MealEntryRow row) {
    return MealEntry(
      id: row.id,
      ownerId: row.ownerId,
      mealDate: LocalDate.parse(row.mealDateIso),
      mealSlot: MealSlot.values.byName(row.mealSlot),
      plannedServings: row.plannedServings,
      snapshot: MealRecipeSnapshot.fromJsonString(row.snapshotJson),
      cookingStatus: MealCookingStatus.values.byName(row.cookingStatus),
      version: row.version,
      isDeleted: row.isDeleted,
      createdAtUtc: row.createdAtUtc,
      updatedAtUtc: row.updatedAtUtc,
    );
  }
}

extension on MealEntry {
  MealEntry copyWithServings(int newServings, DateTime updated) {
    return MealEntry(
      id: id,
      ownerId: ownerId,
      mealDate: mealDate,
      mealSlot: mealSlot,
      plannedServings: newServings,
      snapshot: snapshot,
      cookingStatus: cookingStatus,
      version: version,
      isDeleted: isDeleted,
      createdAtUtc: createdAtUtc,
      updatedAtUtc: updated,
    );
  }
}

final mealPlanRepositoryProvider = Provider<MealPlanRepository>((ref) {
  return DriftMealPlanRepository(
    database: ref.watch(appDatabaseProvider),
    ownerContextProvider: ref.watch(ownerContextProvider.notifier),
    idGenerator: ref.watch(idGeneratorProvider),
  );
});
