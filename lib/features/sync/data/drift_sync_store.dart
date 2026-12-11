import 'dart:convert';

import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/ownership/owner_context.dart';
import '../../../core/utils/id_generator.dart';
import '../../../core/quantity/exact_quantity.dart';
import '../../../core/quantity/measurement_unit.dart';
import '../../meal_plans/domain/cooking_event.dart';
import '../../meal_plans/domain/meal_entry.dart';
import '../domain/outbox_entry.dart';
import '../domain/sync_remote_gateway.dart';

/// Reads sync cursors and atomically applies pulled cloud changes to Drift.
class DriftSyncStore {
  DriftSyncStore(this._db);

  final AppDatabase _db;

  /// One-time recovery for legacy writes rejected before starter seeds were uploaded.
  /// The original rejection stays in the audit until its replacement is accepted.
  Future<void> prepareReferenceRepairs(OwnerContext owner) async {
    if (!owner.isSyncEligible) return;
    await _db.runInTransaction(() async {
      final operations =
          await (_db.select(_db.syncOutboxEntries)
                ..where((t) => t.ownerId.equals(owner.ownerId))
                ..orderBy([
                  (t) => OrderingTerm.asc(t.createdAtUtc),
                  (_) => OrderingTerm.asc(const CustomExpression<int>('rowid')),
                ]))
              .get();
      final repairedIds = operations
          .map(
            (op) => (jsonDecode(op.payloadJson) as Map)['_referenceRepairOf'],
          )
          .whereType<String>()
          .toSet();
      final ingredients =
          await (_db.select(_db.ingredients)..where(
                (t) =>
                    t.ownerId.equals(owner.ownerId) & t.isDeleted.equals(false),
              ))
              .get();
      final ownedIds = ingredients.map((i) => i.id).toSet();
      final starterIds = ingredients
          .where((i) => i.isStarterCatalog)
          .map((i) => i.id)
          .toSet();
      for (var index = 0; index < operations.length; index++) {
        final op = operations[index];
        final eligible =
            (op.aggregateType == 'pantry_lot' && op.errorCode == '42501') ||
            (op.aggregateType == 'recipe' && op.errorCode == '23503');
        if (!eligible ||
            op.status != OutboxStatus.rejected.name ||
            repairedIds.contains(op.operationId)) {
          continue;
        }
        final payload = jsonDecode(op.payloadJson) as Map<String, dynamic>;
        if (payload.containsKey('_referenceRepairOf') ||
            op.operationType != OutboxOperationTypes.create) {
          continue;
        }
        final references = <String>{
          if (payload['ingredientId'] is String)
            payload['ingredientId'] as String,
          for (final item in payload['ingredients'] as List? ?? const [])
            if ((item as Map)['ingredientId'] is String)
              item['ingredientId'] as String,
        };
        if (references.isEmpty ||
            !ownedIds.containsAll(references) ||
            !references.any(starterIds.contains)) {
          continue;
        }
        final superseded = operations
            .skip(index + 1)
            .any(
              (later) =>
                  later.aggregateId == op.aggregateId &&
                  later.status == OutboxStatus.accepted.name &&
                  (later.operationType == OutboxOperationTypes.softDelete ||
                      (jsonDecode(later.payloadJson) as Map).containsKey(
                        'name',
                      )),
            );
        if (superseded) continue;
        if (op.aggregateType == 'recipe') {
          final recipe =
              await (_db.select(_db.recipes)..where(
                    (t) =>
                        t.ownerId.equals(owner.ownerId) &
                        t.id.equals(op.aggregateId),
                  ))
                  .getSingleOrNull();
          if (recipe == null || recipe.isDeleted) continue;
          payload['isFavorite'] = recipe.isFavorite;
        }
        payload['_referenceRepairOf'] = op.operationId;
        final repair = await _db.insertOutboxOperation(
          owner: owner,
          idGenerator: UuidV4Generator(),
          operation: NewOutboxOperation(
            aggregateType: op.aggregateType,
            aggregateId: op.aggregateId,
            operationType: op.operationType,
            payloadVersion: op.payloadVersion,
            payloadJson: jsonEncode(payload),
            dependsOnOperationId: op.dependsOnOperationId,
          ),
        );
        // Later edits must wait for the missing parent to be restored first.
        for (final later in operations.skip(index + 1)) {
          if (later.aggregateId != op.aggregateId ||
              later.dependsOnOperationId != null ||
              !{
                OutboxStatus.pending.name,
                OutboxStatus.unknownResult.name,
                OutboxStatus.sending.name,
              }.contains(later.status)) {
            continue;
          }
          await (_db.update(_db.syncOutboxEntries)..where(
                (t) =>
                    t.ownerId.equals(owner.ownerId) &
                    t.operationId.equals(later.operationId),
              ))
              .write(
                SyncOutboxEntriesCompanion(
                  dependsOnOperationId: Value(repair.operationId),
                ),
              );
        }
      }
    });
  }

  Future<int> completeReferenceRepairs(String ownerId) async {
    return _db.runInTransaction(() async {
      final accepted =
          await (_db.select(_db.syncOutboxEntries)..where(
                (t) =>
                    t.ownerId.equals(ownerId) &
                    t.status.equals(OutboxStatus.accepted.name),
              ))
              .get();
      var completed = 0;
      for (final op in accepted) {
        final originalId =
            (jsonDecode(op.payloadJson) as Map)['_referenceRepairOf'];
        if (originalId is! String) continue;
        completed +=
            await (_db.update(_db.syncOutboxEntries)..where(
                  (t) =>
                      t.ownerId.equals(ownerId) &
                      t.operationId.equals(originalId) &
                      t.aggregateId.equals(op.aggregateId) &
                      t.aggregateType.equals(op.aggregateType) &
                      t.status.equals(OutboxStatus.rejected.name),
                ))
                .write(
                  SyncOutboxEntriesCompanion(
                    status: Value(OutboxStatus.resolved.name),
                    updatedAtUtc: Value(DateTime.now().toUtc()),
                  ),
                );
      }
      return completed;
    });
  }

  Future<void> recoverRejectedRecipes(String ownerId) {
    return _db.runInTransaction(() async {
      await _restoreRejectedRecipes(ownerId);
    });
  }

  // Recover content lost by older clients after a failed multi-request push.
  // The latest full-content operation wins, including later saves/deletions.
  Future<Set<String>> _restoreRejectedRecipes(String ownerId) async {
    final operations =
        await (_db.select(_db.syncOutboxEntries)
              ..where(
                (t) =>
                    t.ownerId.equals(ownerId) &
                    t.aggregateType.equals('recipe'),
              )
              ..orderBy([
                (t) => OrderingTerm.desc(t.createdAtUtc),
                (_) => OrderingTerm.desc(const CustomExpression<int>('rowid')),
              ]))
            .get();
    final seen = <String>{};
    final protected = <String>{};
    for (final op in operations) {
      final payload = jsonDecode(op.payloadJson) as Map<String, dynamic>;
      if (!payload.containsKey('ingredients') &&
          op.operationType != OutboxOperationTypes.softDelete) {
        continue;
      }
      if (!seen.add(op.aggregateId) ||
          op.status != OutboxStatus.rejected.name ||
          !payload.containsKey('ingredients')) {
        continue;
      }
      protected.add(op.aggregateId);
      final recipe =
          await (_db.select(_db.recipes)..where(
                (t) =>
                    t.ownerId.equals(ownerId) &
                    t.id.equals(op.aggregateId) &
                    t.isDeleted.equals(false),
              ))
              .getSingleOrNull();
      if (recipe == null) continue;
      final ingredients =
          await (_db.select(_db.recipeIngredients)..where(
                (t) =>
                    t.ownerId.equals(ownerId) &
                    t.recipeId.equals(op.aggregateId),
              ))
              .get();
      final steps =
          await (_db.select(_db.recipeSteps)..where(
                (t) =>
                    t.ownerId.equals(ownerId) &
                    t.recipeId.equals(op.aggregateId),
              ))
              .get();
      if (ingredients.isNotEmpty && steps.isNotEmpty) continue;
      if (ingredients.isEmpty) {
        for (final item in payload['ingredients'] as List) {
          await _db
              .into(_db.recipeIngredients)
              .insert(
                RecipeIngredientsCompanion.insert(
                  id: item['id'] as String,
                  ownerId: ownerId,
                  recipeId: op.aggregateId,
                  ingredientId: Value(item['ingredientId'] as String?),
                  displayName: item['displayName'] as String,
                  quantityMillis: Value(
                    (item['quantityMillis'] as num?)?.toInt(),
                  ),
                  unit: Value(item['unit'] as String?),
                  isOptional: Value(item['isOptional'] as bool? ?? false),
                  note: Value(item['note'] as String?),
                  sortOrder: (item['sortOrder'] as num?)?.toInt() ?? 0,
                ),
              );
        }
      }
      if (steps.isEmpty) {
        for (final step in payload['steps'] as List) {
          await _db
              .into(_db.recipeSteps)
              .insert(
                RecipeStepsCompanion.insert(
                  id: step['id'] as String,
                  ownerId: ownerId,
                  recipeId: op.aggregateId,
                  stepNumber: (step['stepNumber'] as num).toInt(),
                  instruction: step['instruction'] as String,
                ),
              );
        }
      }
      await (_db.update(_db.recipes)..where(
            (t) => t.ownerId.equals(ownerId) & t.id.equals(op.aggregateId),
          ))
          .write(
            RecipesCompanion(
              name: Value(payload['name'] as String),
              baseServings: Value((payload['baseServings'] as num).toInt()),
              estimatedMinutes: Value(
                (payload['estimatedMinutes'] as num?)?.toInt(),
              ),
              source: Value(payload['source'] as String),
              updatedAtUtc: Value(DateTime.now().toUtc()),
            ),
          );
    }
    return protected;
  }

  Future<String?> readCursor(String ownerId) async {
    final row = await (_db.select(
      _db.syncCursors,
    )..where((tbl) => tbl.ownerId.equals(ownerId))).getSingleOrNull();
    return row?.cursorValue;
  }

  /// Transitions a newly-rejected cooking outbox operation into
  /// [CookingEventStatus.rejectedByServer] and [MealCookingStatus.needsSyncResolution],
  /// reversing its local stock deduction until server pull overwrites with truth.
  Future<void> reconcileRejectedOperation({
    required String ownerId,
    required OutboxEntry entry,
  }) async {
    if (entry.aggregateType != 'cooking_event' ||
        entry.operationType != OutboxOperationTypes.cookConfirm) {
      return;
    }
    final now = DateTime.now().toUtc();
    await _db.runInTransaction(() async {
      await _markCookingEventRejectedAndReverseIfNeeded(
        ownerId: ownerId,
        cookingEventId: entry.aggregateId,
        pulledLotIds: const {},
        now: now,
      );
    });
  }

  Future<void> applyPull({
    required String ownerId,
    required SyncPullBundle bundle,
    required Set<String> activeLocalAggregateIds,
  }) async {
    await _db.runInTransaction(() async {
      // Reconcile any local pending/unknownResult outbox ops that the server
      // has already processed (e.g. when a push response was lost in transit).
      final reconciledAggregateIds = <String>{};
      final now = DateTime.now().toUtc();
      for (final op in bundle.processedOperations) {
        final opId = op['operation_id'] as String;
        final status = op['status'] as String;
        final aggId = op['aggregate_id'] as String?;
        final localOutbox =
            await (_db.select(_db.syncOutboxEntries)..where(
                  (tbl) =>
                      tbl.ownerId.equals(ownerId) &
                      tbl.operationId.equals(opId),
                ))
                .getSingleOrNull();
        if (localOutbox == null) continue;

        if (status == 'accepted' &&
            localOutbox.status != OutboxStatus.accepted.name) {
          await (_db.update(_db.syncOutboxEntries)..where(
                (tbl) =>
                    tbl.ownerId.equals(ownerId) & tbl.operationId.equals(opId),
              ))
              .write(
                SyncOutboxEntriesCompanion(
                  status: Value(OutboxStatus.accepted.name),
                  updatedAtUtc: Value(now),
                ),
              );
          if (aggId != null) {
            reconciledAggregateIds.add(aggId);
          }
        } else if (status == 'rejected' &&
            localOutbox.status != OutboxStatus.rejected.name &&
            localOutbox.status != OutboxStatus.resolved.name) {
          await (_db.update(_db.syncOutboxEntries)..where(
                (tbl) =>
                    tbl.ownerId.equals(ownerId) & tbl.operationId.equals(opId),
              ))
              .write(
                SyncOutboxEntriesCompanion(
                  status: Value(OutboxStatus.rejected.name),
                  errorCode: Value(op['result_code'] as String?),
                  errorMessage: Value(op['result_message'] as String?),
                  updatedAtUtc: Value(now),
                ),
              );
        }
      }

      final pulledLotIds = bundle.pantryLots
          .map((r) => r['id'] as String)
          .toSet();
      final rejectedOps =
          await (_db.select(_db.syncOutboxEntries)..where(
                (tbl) =>
                    tbl.ownerId.equals(ownerId) &
                    tbl.status.equals(OutboxStatus.rejected.name),
              ))
              .get();
      final rejectedOpIds = rejectedOps.map((o) => o.operationId).toSet();
      final protectedMealIds = <String>{};
      final protectedCookingEventIds = <String>{};

      for (final op in rejectedOps) {
        if (op.aggregateType == 'cooking_event' &&
            op.operationType == OutboxOperationTypes.cookConfirm) {
          protectedCookingEventIds.add(op.aggregateId);
          final mealEntryId = await _markCookingEventRejectedAndReverseIfNeeded(
            ownerId: ownerId,
            cookingEventId: op.aggregateId,
            pulledLotIds: pulledLotIds,
            now: now,
          );
          if (mealEntryId != null) {
            protectedMealIds.add(mealEntryId);
          }
        }
      }

      final skipIds = activeLocalAggregateIds.difference(
        reconciledAggregateIds,
      );
      skipIds.addAll(await _restoreRejectedRecipes(ownerId));

      for (final row in bundle.ingredients) {
        final id = row['id'] as String;
        if (skipIds.contains(id)) continue;
        await _db
            .into(_db.ingredients)
            .insertOnConflictUpdate(
              IngredientsCompanion.insert(
                id: id,
                ownerId: ownerId,
                name: row['name'] as String,
                normalizedName: row['normalized_name'] as String,
                unitGroup: row['unit_group'] as String,
                defaultUnit: row['default_unit'] as String,
                isStarterCatalog: Value(
                  row['is_starter_catalog'] as bool? ?? false,
                ),
                version: Value(row['version'] as int?),
                isDeleted: Value(row['is_deleted'] as bool? ?? false),
                createdAtUtc: DateTime.parse(row['created_at'] as String)
                    .toUtc(),
                updatedAtUtc: DateTime.parse(row['updated_at'] as String)
                    .toUtc(),
              ),
            );
      }

      for (final row in bundle.pantryLots) {
        final id = row['id'] as String;
        if (skipIds.contains(id)) continue;
        await _db
            .into(_db.pantryLots)
            .insertOnConflictUpdate(
              PantryLotsCompanion.insert(
                id: id,
                ownerId: ownerId,
                ingredientId: row['ingredient_id'] as String,
                quantityMillis: (row['quantity_millis'] as num).toInt(),
                unit: row['unit'] as String,
                expiryDateIso: Value(row['expiry_date_iso'] as String?),
                hasHistory: Value(row['has_history'] as bool? ?? false),
                version: Value(row['version'] as int?),
                isDeleted: Value(row['is_deleted'] as bool? ?? false),
                createdAtUtc: DateTime.parse(row['created_at'] as String)
                    .toUtc(),
                updatedAtUtc: DateTime.parse(row['updated_at'] as String)
                    .toUtc(),
              ),
            );
      }

      // Re-apply valid pending/unknownResult cooking stock movements ONCE onto
      // server-pulled pantry lots so local pending cooking/undo deltas are kept.
      if (pulledLotIds.isNotEmpty) {
        await _reapplyPendingCookingMovements(
          ownerId: ownerId,
          pulledLotIds: pulledLotIds,
          skipIds: skipIds,
          rejectedOpIds: rejectedOpIds,
          now: now,
        );
      }

      final syncedRecipeIds = <String>{};
      for (final row in bundle.recipes) {
        final id = row['id'] as String;
        if (skipIds.contains(id)) continue;
        syncedRecipeIds.add(id);
        await _db
            .into(_db.recipes)
            .insertOnConflictUpdate(
              RecipesCompanion.insert(
                id: id,
                ownerId: ownerId,
                name: row['name'] as String,
                baseServings: (row['base_servings'] as num).toInt(),
                estimatedMinutes: Value(
                  (row['estimated_minutes'] as num?)?.toInt(),
                ),
                isFavorite: Value(row['is_favorite'] as bool? ?? false),
                source: row['source'] as String,
                version: Value(row['version'] as int?),
                isDeleted: Value(row['is_deleted'] as bool? ?? false),
                createdAtUtc: DateTime.parse(row['created_at'] as String)
                    .toUtc(),
                updatedAtUtc: DateTime.parse(row['updated_at'] as String)
                    .toUtc(),
              ),
            );
      }

      if (syncedRecipeIds.isNotEmpty) {
        await (_db.delete(_db.recipeIngredients)..where(
              (tbl) =>
                  tbl.ownerId.equals(ownerId) &
                  tbl.recipeId.isIn(syncedRecipeIds),
            ))
            .go();
        await (_db.delete(_db.recipeSteps)..where(
              (tbl) =>
                  tbl.ownerId.equals(ownerId) &
                  tbl.recipeId.isIn(syncedRecipeIds),
            ))
            .go();

        for (final row in bundle.recipeIngredients) {
          final recipeId = row['recipe_id'] as String;
          if (!syncedRecipeIds.contains(recipeId)) continue;
          await _db
              .into(_db.recipeIngredients)
              .insert(
                RecipeIngredientsCompanion.insert(
                  id: row['id'] as String,
                  ownerId: ownerId,
                  recipeId: recipeId,
                  ingredientId: Value(row['ingredient_id'] as String?),
                  displayName: row['display_name'] as String,
                  quantityMillis: Value(
                    (row['quantity_millis'] as num?)?.toInt(),
                  ),
                  unit: Value(row['unit'] as String?),
                  isOptional: Value(row['is_optional'] as bool? ?? false),
                  note: Value(row['note'] as String?),
                  sortOrder: (row['sort_order'] as num?)?.toInt() ?? 0,
                ),
              );
        }

        for (final row in bundle.recipeSteps) {
          final recipeId = row['recipe_id'] as String;
          if (!syncedRecipeIds.contains(recipeId)) continue;
          await _db
              .into(_db.recipeSteps)
              .insert(
                RecipeStepsCompanion.insert(
                  id: row['id'] as String,
                  ownerId: ownerId,
                  recipeId: recipeId,
                  stepNumber: (row['step_number'] as num).toInt(),
                  instruction: row['instruction'] as String,
                ),
              );
        }
      }

      for (final row in bundle.mealEntries) {
        final id = row['id'] as String;
        if (skipIds.contains(id) || protectedMealIds.contains(id)) continue;
        final rawSnapshot = row['snapshot_json'];
        final snapshotJson = rawSnapshot is String
            ? rawSnapshot
            : jsonEncode(rawSnapshot);
        await _db
            .into(_db.mealEntries)
            .insertOnConflictUpdate(
              MealEntriesCompanion.insert(
                id: id,
                ownerId: ownerId,
                mealDateIso: row['meal_date_iso'] as String,
                mealSlot: row['meal_slot'] as String,
                plannedServings: (row['planned_servings'] as num).toInt(),
                sourceRecipeId: Value(row['source_recipe_id'] as String?),
                snapshotJson: snapshotJson,
                cookingStatus: row['cooking_status'] as String,
                version: Value(row['version'] as int?),
                isDeleted: Value(row['is_deleted'] as bool? ?? false),
                createdAtUtc: DateTime.parse(row['created_at'] as String)
                    .toUtc(),
                updatedAtUtc: DateTime.parse(row['updated_at'] as String)
                    .toUtc(),
              ),
            );
      }

      for (final row in bundle.cookingEvents) {
        final id = row['id'] as String;
        if (skipIds.contains(id) || protectedCookingEventIds.contains(id)) {
          continue;
        }
        final rawUsages = row['actual_usages_json'];
        final actualUsagesJson = rawUsages is String
            ? rawUsages
            : jsonEncode(rawUsages);
        await _db
            .into(_db.cookingEvents)
            .insertOnConflictUpdate(
              CookingEventsCompanion.insert(
                id: id,
                ownerId: ownerId,
                mealEntryId: row['meal_entry_id'] as String,
                status: row['status'] as String,
                actualUsagesJson: actualUsagesJson,
                createdAtUtc: DateTime.parse(row['created_at'] as String)
                    .toUtc(),
                updatedAtUtc: DateTime.parse(row['updated_at'] as String)
                    .toUtc(),
              ),
            );
      }

      if (bundle.nextCursorIso != null) {
        await _db
            .into(_db.syncCursors)
            .insertOnConflictUpdate(
              SyncCursorsCompanion.insert(
                ownerId: ownerId,
                cursorValue: Value(bundle.nextCursorIso),
                updatedAtUtc: DateTime.now().toUtc(),
              ),
            );
      }
    });
  }

  Future<void> _reapplyPendingCookingMovements({
    required String ownerId,
    required Set<String> pulledLotIds,
    required Set<String> skipIds,
    required Set<String> rejectedOpIds,
    required DateTime now,
  }) async {
    final activeOutboxOps =
        await (_db.select(_db.syncOutboxEntries)..where(
              (tbl) =>
                  tbl.ownerId.equals(ownerId) &
                  tbl.aggregateType.equals('cooking_event') &
                  tbl.status.isIn([
                    OutboxStatus.pending.name,
                    OutboxStatus.sending.name,
                    OutboxStatus.unknownResult.name,
                  ]),
            ))
            .get();

    final validPendingCookingEventIds = <String>{};
    for (final op in activeOutboxOps) {
      if (op.dependsOnOperationId != null &&
          rejectedOpIds.contains(op.dependsOnOperationId)) {
        continue;
      }
      if (op.operationType == OutboxOperationTypes.cookConfirm) {
        validPendingCookingEventIds.add(op.aggregateId);
      } else if (op.operationType == OutboxOperationTypes.cookUndo) {
        final payload = jsonDecode(op.payloadJson) as Map<String, dynamic>;
        final restored =
            payload['restoredLots'] as List<dynamic>? ??
            payload['restoredMovements'] as List<dynamic>? ??
            const [];
        for (final item in restored) {
          final map = item as Map<String, dynamic>;
          final lotId = map['pantryLotId'] as String;
          final restoreMillis =
              ((map['restoredMillis'] ?? map['deltaMillis']) as num).toInt();
          final unitCode = map['unit'] as String;
          if (!pulledLotIds.contains(lotId) || skipIds.contains(lotId)) {
            continue;
          }
          await _applyDeltaToLot(
            ownerId: ownerId,
            lotId: lotId,
            deltaMillis: restoreMillis,
            deltaUnitCode: unitCode,
            now: now,
          );
        }
      }
    }

    if (validPendingCookingEventIds.isNotEmpty) {
      final pendingMovements =
          await (_db.select(_db.stockMovements)..where(
                (tbl) =>
                    tbl.ownerId.equals(ownerId) &
                    tbl.cookingEventId.isIn(validPendingCookingEventIds),
              ))
              .get();
      for (final m in pendingMovements) {
        if (m.deltaMillis >= 0 ||
            !pulledLotIds.contains(m.pantryLotId) ||
            skipIds.contains(m.pantryLotId)) {
          continue;
        }
        await _applyDeltaToLot(
          ownerId: ownerId,
          lotId: m.pantryLotId,
          deltaMillis: m.deltaMillis,
          deltaUnitCode: m.unit,
          now: now,
        );
      }
    }
  }

  Future<void> _applyDeltaToLot({
    required String ownerId,
    required String lotId,
    required int deltaMillis,
    required String deltaUnitCode,
    required DateTime now,
  }) async {
    final lot =
        await (_db.select(_db.pantryLots)..where(
              (tbl) => tbl.ownerId.equals(ownerId) & tbl.id.equals(lotId),
            ))
            .getSingleOrNull();
    if (lot == null) return;

    final lotUnit = MeasurementUnit.fromCode(lot.unit);
    final deltaUnit = MeasurementUnit.fromCode(deltaUnitCode);
    final currentCanon = ExactQuantity.fromMillis(
      lot.quantityMillis,
      lotUnit,
    ).convertTo(lotUnit.canonicalUnit);
    final deltaCanon = ExactQuantity.fromMillis(
      deltaMillis.abs(),
      deltaUnit,
    ).convertTo(lotUnit.canonicalUnit);

    final nextCanonMillis = deltaMillis >= 0
        ? currentCanon.millis + deltaCanon.millis
        : (currentCanon.millis - deltaCanon.millis).clamp(0, 1 << 62);
    final nextBalance = ExactQuantity.fromMillis(
      nextCanonMillis,
      lotUnit.canonicalUnit,
    ).inPreferredUnit(lotUnit);

    await (_db.update(_db.pantryLots)
          ..where((tbl) => tbl.ownerId.equals(ownerId) & tbl.id.equals(lot.id)))
        .write(
          PantryLotsCompanion(
            quantityMillis: Value(nextBalance.millis),
            unit: Value(nextBalance.unit.code),
            updatedAtUtc: Value(now),
          ),
        );
  }

  Future<String?> _markCookingEventRejectedAndReverseIfNeeded({
    required String ownerId,
    required String cookingEventId,
    required Set<String> pulledLotIds,
    required DateTime now,
  }) async {
    final eventRow =
        await (_db.select(_db.cookingEvents)..where(
              (tbl) =>
                  tbl.ownerId.equals(ownerId) & tbl.id.equals(cookingEventId),
            ))
            .getSingleOrNull();
    if (eventRow == null) return null;

    if (eventRow.status == CookingEventStatus.confirmed.name ||
        eventRow.status == CookingEventStatus.undone.name) {
      final wasConfirmed = eventRow.status == CookingEventStatus.confirmed.name;
      await (_db.update(_db.cookingEvents)..where(
            (tbl) =>
                tbl.ownerId.equals(ownerId) & tbl.id.equals(cookingEventId),
          ))
          .write(
            CookingEventsCompanion(
              status: Value(CookingEventStatus.rejectedByServer.name),
              updatedAtUtc: Value(now),
            ),
          );

      await (_db.update(_db.mealEntries)..where(
            (tbl) =>
                tbl.ownerId.equals(ownerId) &
                tbl.id.equals(eventRow.mealEntryId),
          ))
          .write(
            MealEntriesCompanion(
              cookingStatus: Value(MealCookingStatus.needsSyncResolution.name),
              updatedAtUtc: Value(now),
            ),
          );

      if (wasConfirmed) {
        final movements =
            await (_db.select(_db.stockMovements)..where(
                  (tbl) =>
                      tbl.ownerId.equals(ownerId) &
                      tbl.cookingEventId.equals(cookingEventId),
                ))
                .get();
        for (final m in movements) {
          if (pulledLotIds.contains(m.pantryLotId) || m.deltaMillis >= 0) {
            continue;
          }
          await _applyDeltaToLot(
            ownerId: ownerId,
            lotId: m.pantryLotId,
            deltaMillis: -m.deltaMillis,
            deltaUnitCode: m.unit,
            now: now,
          );
        }
      }
    }

    return eventRow.mealEntryId;
  }
}
