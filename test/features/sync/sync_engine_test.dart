import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:smart_recipe_planner/core/database/app_database.dart';
import 'package:smart_recipe_planner/core/errors/app_failure.dart';
import 'package:smart_recipe_planner/core/ownership/owner_context.dart';
import 'package:smart_recipe_planner/core/quantity/exact_quantity.dart';
import 'package:smart_recipe_planner/core/quantity/measurement_unit.dart';
import 'package:smart_recipe_planner/core/time/local_date.dart';
import 'package:smart_recipe_planner/core/utils/id_generator.dart';
import 'package:smart_recipe_planner/features/meal_plans/data/drift_meal_plan_repository.dart';
import 'package:smart_recipe_planner/features/meal_plans/domain/cooking_event.dart';
import 'package:smart_recipe_planner/features/meal_plans/domain/meal_entry.dart';
import 'package:smart_recipe_planner/features/pantry/data/drift_pantry_repository.dart';
import 'package:smart_recipe_planner/features/recipes/data/drift_recipe_repository.dart';
import 'package:smart_recipe_planner/features/recipes/domain/recipe.dart';
import 'package:smart_recipe_planner/features/sync/data/drift_outbox_repository.dart';
import 'package:smart_recipe_planner/features/sync/data/drift_sync_reconciliation_repository.dart';
import 'package:smart_recipe_planner/features/sync/data/drift_sync_store.dart';
import 'package:smart_recipe_planner/features/sync/domain/outbox_entry.dart';
import 'package:smart_recipe_planner/features/sync/domain/sync_engine.dart';
import 'package:smart_recipe_planner/features/sync/domain/sync_remote_gateway.dart';

class _StaticOwnerProvider implements OwnerContextProvider {
  _StaticOwnerProvider(this.currentOwner);

  @override
  final OwnerContext? currentOwner;

  @override
  OwnerContext requireOwner() => currentOwner!;

  @override
  Stream<OwnerContext?> watchOwner() => Stream.value(currentOwner);
}

class _InMemoryCloudGateway implements SyncRemoteGateway {
  SyncPushOutcome? forcedOutcome;
  bool simulateLostResponseAfterApply = false;
  final Set<String> processedOps = {};
  final List<Map<String, dynamic>> processedOperationRows = [];
  final List<String> pushedOrder = [];
  final List<Map<String, dynamic>> ingredients = [];
  final List<Map<String, dynamic>> pantryLots = [];
  final List<Map<String, dynamic>> recipes = [];
  final List<Map<String, dynamic>> recipeIngredients = [];
  final List<Map<String, dynamic>> recipeSteps = [];
  final List<Map<String, dynamic>> mealEntries = [];
  final List<Map<String, dynamic>> cookingEvents = [];
  final List<Map<String, dynamic>> stockMovements = [];

  @override
  Future<SyncPushResult> pushOperation({
    required String ownerId,
    required OutboxEntry entry,
  }) async {
    if (forcedOutcome != null && forcedOutcome != SyncPushOutcome.accepted) {
      return SyncPushResult(
        outcome: forcedOutcome!,
        errorCode: forcedOutcome!.name,
        errorMessage: 'Forced ${forcedOutcome!.name}',
      );
    }

    final existingProcessed = processedOperationRows
        .where((r) => r['operation_id'] == entry.operationId)
        .toList();
    if (existingProcessed.isNotEmpty) {
      final row = existingProcessed.first;
      if (row['status'] == 'rejected') {
        return SyncPushResult(
          outcome: SyncPushOutcome.rejected,
          errorCode: row['result_code'] as String?,
          errorMessage: row['result_message'] as String?,
        );
      }
      return const SyncPushResult(outcome: SyncPushOutcome.accepted);
    }

    processedOps.add(entry.operationId);
    pushedOrder.add(entry.operationId);

    final payload = jsonDecode(entry.payloadJson) as Map<String, dynamic>;
    final nowIso = DateTime.now().toUtc().toIso8601String();

    switch (entry.aggregateType) {
      case 'ingredient':
        ingredients.add({
          'id': entry.aggregateId,
          'owner_id': ownerId,
          'name': payload['name'],
          'normalized_name': payload['normalizedName'],
          'unit_group': payload['unitGroup'],
          'default_unit': payload['defaultUnit'],
          'is_starter_catalog': payload['isStarterCatalog'] ?? false,
          'version': 1,
          'is_deleted': false,
          'created_at': nowIso,
          'updated_at': nowIso,
        });
      case 'pantry_lot':
        if (entry.operationType == OutboxOperationTypes.stockAdjust) {
          final existing = pantryLots.firstWhere(
            (r) => r['id'] == entry.aggregateId,
          );
          existing['quantity_millis'] = payload['quantityMillis'];
          if (payload.containsKey('unit')) {
            existing['unit'] = payload['unit'];
          }
          if (payload.containsKey('expiryDateIso')) {
            existing['expiry_date_iso'] = payload['expiryDateIso'];
          }
          existing['updated_at'] = nowIso;
        } else {
          pantryLots.removeWhere((r) => r['id'] == entry.aggregateId);
          if (entry.operationType != OutboxOperationTypes.softDelete) {
            pantryLots.add({
              'id': entry.aggregateId,
              'owner_id': ownerId,
              'ingredient_id': payload['ingredientId'],
              'quantity_millis': payload['quantityMillis'],
              'unit': payload['unit'],
              'expiry_date_iso': payload['expiryDateIso'],
              'has_history': false,
              'version': 1,
              'is_deleted': false,
              'created_at': nowIso,
              'updated_at': nowIso,
            });
          }
        }
      case 'recipe':
        recipes.add({
          'id': entry.aggregateId,
          'owner_id': ownerId,
          'name': payload['name'],
          'base_servings': payload['baseServings'],
          'estimated_minutes': payload['estimatedMinutes'],
          'is_favorite': payload['isFavorite'] ?? false,
          'source': payload['source'],
          'version': 1,
          'is_deleted': false,
          'created_at': nowIso,
          'updated_at': nowIso,
        });
        for (final i
            in (payload['ingredients'] as List<dynamic>? ?? const [])) {
          final m = i as Map<String, dynamic>;
          recipeIngredients.add({
            'id': m['id'],
            'owner_id': ownerId,
            'recipe_id': entry.aggregateId,
            'ingredient_id': m['ingredientId'],
            'display_name': m['displayName'],
            'quantity_millis': m['quantityMillis'],
            'unit': m['unit'],
            'is_optional': m['isOptional'] ?? false,
            'note': m['note'],
            'sort_order': m['sortOrder'] ?? 0,
          });
        }
        for (final s in (payload['steps'] as List<dynamic>? ?? const [])) {
          final m = s as Map<String, dynamic>;
          recipeSteps.add({
            'id': m['id'],
            'owner_id': ownerId,
            'recipe_id': entry.aggregateId,
            'step_number': m['stepNumber'],
            'instruction': m['instruction'],
          });
        }
      case 'meal_entry':
        mealEntries.add({
          'id': entry.aggregateId,
          'owner_id': ownerId,
          'meal_date_iso': payload['mealDateIso'],
          'meal_slot': payload['mealSlot'],
          'planned_servings': payload['plannedServings'],
          'source_recipe_id': payload['sourceRecipeId'],
          'snapshot_json': jsonDecode(payload['snapshotJson'] as String),
          'cooking_status': 'planned',
          'version': 1,
          'is_deleted': false,
          'created_at': nowIso,
          'updated_at': nowIso,
        });
      case 'cooking_event':
        if (entry.operationType == OutboxOperationTypes.cookConfirm) {
          final allocs =
              (payload['lotAllocations'] as List<dynamic>? ?? const [])
                  .cast<Map<String, dynamic>>();
          for (final a in allocs) {
            final lot = pantryLots.firstWhere(
              (l) => l['id'] == a['pantryLotId'],
            );
            final lotUnit = MeasurementUnit.fromCode(lot['unit'] as String);
            final allocUnit = MeasurementUnit.fromCode(a['unit'] as String);
            final lotQty = ExactQuantity.fromMillis(
              lot['quantity_millis'] as int,
              lotUnit,
            );
            final deductQty = ExactQuantity.fromMillis(
              a['deductedMillis'] as int,
              allocUnit,
            );
            if (!lotUnit.isCompatibleWith(allocUnit) ||
                lotQty.convertTo(lotUnit.canonicalUnit).millis <
                    deductQty.convertTo(lotUnit.canonicalUnit).millis) {
              processedOperationRows.add({
                'operation_id': entry.operationId,
                'owner_id': ownerId,
                'aggregate_type': entry.aggregateType,
                'aggregate_id': entry.aggregateId,
                'operation_type': entry.operationType,
                'status': 'rejected',
                'result_code': 'insufficient_stock',
                'result_message':
                    'Tồn kho trên máy chủ không đủ để trừ theo ghi nhận.',
              });
              return const SyncPushResult(
                outcome: SyncPushOutcome.rejected,
                errorCode: 'insufficient_stock',
                errorMessage:
                    'Tồn kho trên máy chủ không đủ để trừ theo ghi nhận.',
              );
            }
          }
          for (final a in allocs) {
            final lot = pantryLots.firstWhere(
              (l) => l['id'] == a['pantryLotId'],
            );
            final lotUnit = MeasurementUnit.fromCode(lot['unit'] as String);
            final allocUnit = MeasurementUnit.fromCode(a['unit'] as String);
            final lotQty = ExactQuantity.fromMillis(
              lot['quantity_millis'] as int,
              lotUnit,
            );
            final deductQty = ExactQuantity.fromMillis(
              a['deductedMillis'] as int,
              allocUnit,
            );
            final nextBalance =
                (lotQty.convertTo(lotUnit.canonicalUnit) -
                        deductQty.convertTo(lotUnit.canonicalUnit))
                    .inPreferredUnit(lotUnit);
            lot['quantity_millis'] = nextBalance.millis;
            lot['unit'] = nextBalance.unit.code;
            lot['has_history'] = true;
            lot['updated_at'] = nowIso;
            stockMovements.add({
              'cooking_event_id': entry.operationId,
              'pantry_lot_id': a['pantryLotId'],
              'delta_millis': -(a['deductedMillis'] as int),
              'unit': a['unit'],
            });
          }
          final meal = mealEntries.firstWhere(
            (m) => m['id'] == payload['mealEntryId'],
          );
          meal['cooking_status'] = 'cooked';
          meal['updated_at'] = nowIso;
          cookingEvents.add({
            'id': entry.operationId,
            'owner_id': ownerId,
            'meal_entry_id': payload['mealEntryId'],
            'status': 'confirmed',
            'actual_usages_json': payload['actualUsages'] ?? const [],
            'created_at': nowIso,
            'updated_at': nowIso,
          });
        } else if (entry.operationType == OutboxOperationTypes.cookUndo) {
          final origMovs = stockMovements
              .where(
                (m) =>
                    m['cooking_event_id'] == payload['cookingEventId'] &&
                    (m['delta_millis'] as int) < 0,
              )
              .toList(growable: false);
          for (final m in origMovs) {
            final lot = pantryLots.firstWhere(
              (l) => l['id'] == m['pantry_lot_id'],
            );
            final lotUnit = MeasurementUnit.fromCode(lot['unit'] as String);
            final movUnit = MeasurementUnit.fromCode(m['unit'] as String);
            final lotQty = ExactQuantity.fromMillis(
              lot['quantity_millis'] as int,
              lotUnit,
            );
            final restoreQty = ExactQuantity.fromMillis(
              -(m['delta_millis'] as int),
              movUnit,
            );
            final nextBalance =
                (lotQty.convertTo(lotUnit.canonicalUnit) +
                        restoreQty.convertTo(lotUnit.canonicalUnit))
                    .inPreferredUnit(lotUnit);
            lot['quantity_millis'] = nextBalance.millis;
            lot['unit'] = nextBalance.unit.code;
            lot['updated_at'] = nowIso;
          }
          final meal = mealEntries.firstWhere(
            (m) => m['id'] == payload['mealEntryId'],
          );
          meal['cooking_status'] = 'planned';
          meal['updated_at'] = nowIso;
        }
    }

    processedOperationRows.add({
      'operation_id': entry.operationId,
      'owner_id': ownerId,
      'aggregate_type': entry.aggregateType,
      'aggregate_id': entry.aggregateId,
      'operation_type': entry.operationType,
      'status': 'accepted',
    });

    if (simulateLostResponseAfterApply) {
      simulateLostResponseAfterApply = false;
      return const SyncPushResult(
        outcome: SyncPushOutcome.unknownNetworkError,
        errorCode: 'lost_response',
        errorMessage: 'Mất phản hồi sau khi máy chủ áp dụng.',
      );
    }

    return const SyncPushResult(outcome: SyncPushOutcome.accepted);
  }

  @override
  Future<SyncPullBundle> pullChanges({
    required String ownerId,
    String? cursorIso,
  }) async {
    return SyncPullBundle(
      ingredients: ingredients
          .where((r) => r['owner_id'] == ownerId)
          .toList(growable: false),
      pantryLots: pantryLots
          .where((r) => r['owner_id'] == ownerId)
          .toList(growable: false),
      recipes: recipes
          .where((r) => r['owner_id'] == ownerId)
          .toList(growable: false),
      recipeIngredients: recipeIngredients
          .where((r) => r['owner_id'] == ownerId)
          .toList(growable: false),
      recipeSteps: recipeSteps
          .where((r) => r['owner_id'] == ownerId)
          .toList(growable: false),
      mealEntries: mealEntries
          .where((r) => r['owner_id'] == ownerId)
          .toList(growable: false),
      cookingEvents: cookingEvents
          .where((r) => r['owner_id'] == ownerId)
          .toList(growable: false),
      processedOperations: processedOperationRows
          .where((r) => r['owner_id'] == ownerId)
          .toList(growable: false),
      nextCursorIso: DateTime.now().toUtc().toIso8601String(),
    );
  }
}

void main() {
  late Directory tempDir;
  late File db1File;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('srp_sync_test_');
    db1File = File(p.join(tempDir.path, 'client1.sqlite'));
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('reference repairs are owner scoped, one time, and resolve audit only after acceptance', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final owner = OwnerContext.authenticated(ownerId: 'repair-owner');
    final owners = _StaticOwnerProvider(owner);
    final ids = UuidV4Generator();
    final pantry = DriftPantryRepository(
      database: db,
      ownerContextProvider: owners,
      idGenerator: ids,
    );
    final recipes = DriftRecipeRepository(
      database: db,
      ownerContextProvider: owners,
      idGenerator: ids,
    );
    final outbox = DriftOutboxRepository(
      database: db,
      ownerContextProvider: owners,
      idGenerator: ids,
    );
    await pantry.ensureStarterCatalog();
    final ingredient = (await pantry.listIngredients()).first;
    await pantry.addLot(
      ingredientId: ingredient.id,
      quantity: ExactQuantity.fromDecimal(4, ingredient.defaultUnit),
    );
    final recipe = await recipes.createRecipe(
      RecipeDraft(
        name: 'Repair dish',
        baseServings: 2,
        ingredients: [
          RecipeIngredientDraft(
            ingredientId: ingredient.id,
            displayName: ingredient.name,
            quantity: ExactQuantity.fromDecimal(2, ingredient.defaultUnit),
          ),
        ],
        steps: ['Cook'],
      ),
    );
    final originals = await outbox.listAll();
    for (final op in originals) {
      await outbox.markStatus(
        operationId: op.operationId,
        status: OutboxStatus.rejected,
        errorCode: op.aggregateType == 'recipe' ? '23503' : '42501',
        errorMessage: 'legacy failure',
      );
    }
    await recipes.toggleFavorite(recipe.id, isFavorite: true);
    final favorite = (await outbox.listAll()).last;
    await outbox.markStatus(
      operationId: favorite.operationId,
      status: OutboxStatus.accepted,
    );
    final cooking = await outbox.enqueue(
      const NewOutboxOperation(
        aggregateType: 'cooking_event',
        aggregateId: 'cook',
        operationType: 'cook_confirm',
        payloadJson: '{}',
      ),
    );
    await outbox.markStatus(
      operationId: cooking.operationId,
      status: OutboxStatus.rejected,
      errorCode: 'insufficient_stock',
    );
    final store = DriftSyncStore(db);
    await store.prepareReferenceRepairs(
      OwnerContext.authenticated(ownerId: 'different-owner'),
    );
    expect(await outbox.listAll(), hasLength(4));
    final laterEdit = await outbox.enqueue(
      NewOutboxOperation(
        aggregateType: 'recipe',
        aggregateId: recipe.id,
        operationType: 'update',
        payloadJson: '{"isFavorite":false}',
      ),
    );
    await store.prepareReferenceRepairs(owner);
    await store.prepareReferenceRepairs(owner);
    final repairs = (await outbox.listAll())
        .where(
          (op) => (jsonDecode(op.payloadJson) as Map).containsKey(
            '_referenceRepairOf',
          ),
        )
        .toList();
    expect(repairs, hasLength(2));
    expect(
      (await outbox.findByOperationId(laterEdit.operationId))!
          .dependsOnOperationId,
      repairs.singleWhere((op) => op.aggregateType == 'recipe').operationId,
    );
    expect(await store.completeReferenceRepairs(owner.ownerId), 0);
    final recipeRepair = repairs.singleWhere(
      (op) => op.aggregateType == 'recipe',
    );
    expect((jsonDecode(recipeRepair.payloadJson) as Map)['isFavorite'], isTrue);
    for (final op in repairs) {
      await outbox.markStatus(
        operationId: op.operationId,
        status: OutboxStatus.unknownResult,
      );
    }
    await store.prepareReferenceRepairs(owner);
    expect(await outbox.listAll(), hasLength(7));
    for (final op in repairs) {
      await outbox.markStatus(
        operationId: op.operationId,
        status: OutboxStatus.accepted,
      );
    }
    expect(await store.completeReferenceRepairs('different-owner'), 0);
    expect(await store.completeReferenceRepairs(owner.ownerId), 2);
    expect(await store.completeReferenceRepairs(owner.ownerId), 0);
    for (final op in originals) {
      final audit = (await outbox.findByOperationId(op.operationId))!;
      expect(audit.status, OutboxStatus.resolved);
      expect(audit.errorMessage, 'legacy failure');
    }
    expect(
      (await outbox.findByOperationId(cooking.operationId))!.status,
      OutboxStatus.rejected,
    );
    final deletedLot = await pantry.addLot(
      ingredientId: ingredient.id,
      quantity: ExactQuantity.fromDecimal(1, ingredient.defaultUnit),
    );
    final failedCreate = (await outbox.listAll()).singleWhere(
      (op) => op.aggregateId == deletedLot.id,
    );
    await outbox.markStatus(
      operationId: failedCreate.operationId,
      status: OutboxStatus.rejected,
      errorCode: '42501',
    );
    await pantry.removeOrZeroLot(deletedLot.id);
    final deletion = (await outbox.listAll()).singleWhere(
      (op) =>
          op.aggregateId == deletedLot.id &&
          op.operationType == OutboxOperationTypes.softDelete,
    );
    await outbox.markStatus(
      operationId: deletion.operationId,
      status: OutboxStatus.accepted,
    );
    final countBefore = (await outbox.listAll()).length;
    await store.prepareReferenceRepairs(owner);
    expect(await outbox.listAll(), hasLength(countBefore));
  });

  test('recovers rejected recipe children, protects them on pull, and honors a later save', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final owner = OwnerContext.authenticated(ownerId: 'recovery-owner');
    final owners = _StaticOwnerProvider(owner);
    final ids = UuidV4Generator();
    final pantry = DriftPantryRepository(
      database: db,
      ownerContextProvider: owners,
      idGenerator: ids,
    );
    await pantry.ensureStarterCatalog();
    final ingredient = (await pantry.listIngredients()).first;
    final recipes = DriftRecipeRepository(
      database: db,
      ownerContextProvider: owners,
      idGenerator: ids,
    );
    final outbox = DriftOutboxRepository(
      database: db,
      ownerContextProvider: owners,
      idGenerator: ids,
    );
    final draft = RecipeDraft(
      name: 'Món cần khôi phục',
      baseServings: 2,
      ingredients: [
        RecipeIngredientDraft(
          ingredientId: ingredient.id,
          displayName: ingredient.name,
          quantity: ExactQuantity.fromDecimal(2, ingredient.defaultUnit),
        ),
      ],
      steps: ['Sơ chế', 'Nấu chín'],
    );
    final recipe = await recipes.createRecipe(draft);
    final operation = (await outbox.listAll()).single;
    await outbox.markStatus(
      operationId: operation.operationId,
      status: OutboxStatus.rejected,
      errorCode: '23503',
    );
    // A later favorite operation must not hide the recoverable content payload.
    await recipes.toggleFavorite(recipe.id, isFavorite: true);
    final favorite = (await outbox.listAll()).last;
    await outbox.markStatus(
      operationId: favorite.operationId,
      status: OutboxStatus.accepted,
    );
    final cloud = _InMemoryCloudGateway();
    final row = <String, dynamic>{
      'id': recipe.id,
      'owner_id': owner.ownerId,
      'name': recipe.name,
      'base_servings': 2,
      'is_favorite': true,
      'source': 'manual',
      'created_at': recipe.createdAtUtc.toIso8601String(),
      'updated_at': recipe.updatedAtUtc.toIso8601String(),
    };
    cloud.recipes.add(row);
    final bundle = await cloud.pullChanges(ownerId: owner.ownerId);
    final store = DriftSyncStore(db);
    await db.customStatement(
      'DELETE FROM recipe_ingredients WHERE recipe_id = ?',
      [recipe.id],
    );
    await db.customStatement('DELETE FROM recipe_steps WHERE recipe_id = ?', [
      recipe.id,
    ]);
    expect((await recipes.findById(recipe.id))!.ingredients, isEmpty);
    for (var retry = 0; retry < 2; retry++) {
      await store.applyPull(
        ownerId: owner.ownerId,
        bundle: bundle,
        activeLocalAggregateIds: {},
      );
      final recovered = (await recipes.findById(recipe.id))!;
      expect(recovered.ingredients, hasLength(1));
      expect(recovered.steps.map((s) => s.instruction), ['Sơ chế', 'Nấu chín']);
      expect(recovered.isFavorite, isTrue);
    }
    // Recovery is scoped to the active owner.
    await store.applyPull(
      ownerId: 'another-owner',
      bundle: const SyncPullBundle(
        ingredients: [],
        pantryLots: [],
        recipes: [],
        recipeIngredients: [],
        recipeSteps: [],
        mealEntries: [],
      ),
      activeLocalAggregateIds: {},
    );
    expect((await recipes.findById(recipe.id))!.steps, hasLength(2));
    await recipes.updateRecipe(recipe.id, draft);
    final updated = (await outbox.listAll()).last;
    await outbox.markStatus(
      operationId: updated.operationId,
      status: OutboxStatus.accepted,
    );
    // A later accepted content version releases the protection from the old rejection.
    await store.applyPull(
      ownerId: owner.ownerId,
      bundle: bundle,
      activeLocalAggregateIds: {},
    );
    expect((await recipes.findById(recipe.id))!.ingredients, isEmpty);
    expect(
      (await recipes.findById(recipe.id))!.hasCompleteCalculationData,
      isFalse,
    );
  });

  test('pushes offline CRUD, retries network errors without duplicate, and pulls to second client', () async {
    final ownerA = OwnerContext.authenticated(ownerId: 'user-a');
    final ownerProvider = _StaticOwnerProvider(ownerA);
    final idGen = UuidV4Generator();
    final cloud = _InMemoryCloudGateway();

    // Client 1 creates offline ingredient, lot, recipe, and meal entry.
    final db1a = AppDatabase(NativeDatabase(db1File));
    final pantry1 = DriftPantryRepository(
      database: db1a,
      ownerContextProvider: ownerProvider,
      idGenerator: idGen,
    );
    final recipe1 = DriftRecipeRepository(
      database: db1a,
      ownerContextProvider: ownerProvider,
      idGenerator: idGen,
    );
    final meal1 = DriftMealPlanRepository(
      database: db1a,
      ownerContextProvider: ownerProvider,
      idGenerator: idGen,
    );

    final mushroom = await pantry1.createIngredient(
      name: 'Nấm hương',
      defaultUnit: MeasurementUnit.gram,
    );
    await pantry1.addLot(
      ingredientId: mushroom.id,
      quantity: ExactQuantity.fromDecimal(200, MeasurementUnit.gram),
    );
    final soup = await recipe1.createRecipe(
      RecipeDraft(
        name: 'Canh nấm',
        baseServings: 2,
        ingredients: [
          RecipeIngredientDraft(
            ingredientId: mushroom.id,
            displayName: mushroom.name,
            quantity: ExactQuantity.fromDecimal(100, MeasurementUnit.gram),
          ),
        ],
        steps: ['Nấu canh nấm'],
      ),
    );
    await meal1.addMealEntry(
      mealDate: LocalDate(2026, 12, 10),
      mealSlot: MealSlot.lunch,
      recipe: soup,
    );

    // First sync attempt hits network timeout -> marks unknownResult, keeps queue across restart.
    cloud.forcedOutcome = SyncPushOutcome.unknownNetworkError;
    final store1a = DriftSyncStore(db1a);
    final outbox1a = DriftOutboxRepository(
      database: db1a,
      ownerContextProvider: ownerProvider,
      idGenerator: idGen,
    );
    final engine1a = SyncEngine(
      outboxRepository: outbox1a,
      remoteGateway: cloud,
      readCursor: store1a.readCursor,
      applyPull: store1a.applyPull,
    );
    final failedSnap = await engine1a.synchronize(ownerA);
    expect(failedSnap.runState, SyncRunState.error);
    expect(failedSnap.unknownResultCount, 4);
    await db1a.close();

    // Reopen Client 1 DB and retry -> succeeds idempotently!
    cloud.forcedOutcome = null;
    final db1b = AppDatabase(NativeDatabase(db1File));
    final store1b = DriftSyncStore(db1b);
    final outbox1b = DriftOutboxRepository(
      database: db1b,
      ownerContextProvider: ownerProvider,
      idGenerator: idGen,
    );
    final engine1b = SyncEngine(
      outboxRepository: outbox1b,
      remoteGateway: cloud,
      readCursor: store1b.readCursor,
      applyPull: store1b.applyPull,
    );
    final okSnap = await engine1b.synchronize(ownerA);
    expect(okSnap.runState, SyncRunState.idle);
    expect(okSnap.totalUnsynced, 0);
    expect(cloud.pushedOrder, hasLength(4));
    expect(await store1b.readCursor('user-a'), isNotNull);
    await db1b.close();

    // Client 2 (fresh DB) pulls all 4 entities from cloud!
    final db2 = AppDatabase(NativeDatabase.memory());
    final store2 = DriftSyncStore(db2);
    final outbox2 = DriftOutboxRepository(
      database: db2,
      ownerContextProvider: ownerProvider,
      idGenerator: idGen,
    );
    final engine2 = SyncEngine(
      outboxRepository: outbox2,
      remoteGateway: cloud,
      readCursor: store2.readCursor,
      applyPull: store2.applyPull,
    );
    await engine2.synchronize(ownerA);

    final pantry2 = DriftPantryRepository(
      database: db2,
      ownerContextProvider: ownerProvider,
      idGenerator: idGen,
    );
    final recipe2 = DriftRecipeRepository(
      database: db2,
      ownerContextProvider: ownerProvider,
      idGenerator: idGen,
    );
    final meal2 = DriftMealPlanRepository(
      database: db2,
      ownerContextProvider: ownerProvider,
      idGenerator: idGen,
    );

    expect(await pantry2.listIngredients(), hasLength(1));
    expect(await pantry2.listLots(), hasLength(1));
    expect(await recipe2.listRecipes(), hasLength(1));
    expect(await meal2.listWeek(LocalDate(2026, 12, 7)), hasLength(1));

    await db2.close();
  });

  test('preserves pending on unauthorized, distinguishes rejected, and blocks devFixture', () async {
    final ownerA = OwnerContext.authenticated(ownerId: 'user-a');
    final devOwner = OwnerContext.devFixture();
    final cloud = _InMemoryCloudGateway();
    final db = AppDatabase(NativeDatabase.memory());
    final store = DriftSyncStore(db);
    final idGen = UuidV4Generator();

    // Dev fixture never pushes to cloud.
    final devOutbox = DriftOutboxRepository(
      database: db,
      ownerContextProvider: _StaticOwnerProvider(devOwner),
      idGenerator: idGen,
    );
    await devOutbox.enqueue(
      const NewOutboxOperation(
        aggregateType: 'ingredient',
        aggregateId: 'dev-ing',
        operationType: OutboxOperationTypes.create,
        payloadJson: '{}',
      ),
    );
    final devEngine = SyncEngine(
      outboxRepository: devOutbox,
      remoteGateway: cloud,
      readCursor: store.readCursor,
      applyPull: store.applyPull,
    );
    await devEngine.synchronize(devOwner);
    expect(cloud.pushedOrder, isEmpty);

    // Unauthorized keeps pending; rejected moves to needsAttention.
    final outboxA = DriftOutboxRepository(
      database: db,
      ownerContextProvider: _StaticOwnerProvider(ownerA),
      idGenerator: idGen,
    );
    await outboxA.enqueue(
      const NewOutboxOperation(
        aggregateType: 'ingredient',
        aggregateId: 'ing-a',
        operationType: OutboxOperationTypes.create,
        payloadJson: '{"name":"Muối","normalizedName":"muối","unitGroup":"mass","defaultUnit":"g"}',
      ),
    );
    final engineA = SyncEngine(
      outboxRepository: outboxA,
      remoteGateway: cloud,
      readCursor: store.readCursor,
      applyPull: store.applyPull,
    );

    cloud.forcedOutcome = SyncPushOutcome.unauthorized;
    final unauthSnap = await engineA.synchronize(ownerA);
    expect(unauthSnap.runState, SyncRunState.error);
    expect(unauthSnap.pendingCount, 1);

    cloud.forcedOutcome = SyncPushOutcome.rejected;
    final rejectedSnap = await engineA.synchronize(ownerA);
    expect(rejectedSnap.runState, SyncRunState.needsAttention);
    expect(rejectedSnap.rejectedCount, 1);

    await db.close();
  });

  test('F04.3: reconciles lost push response by operationId without double-deducting stock', () async {
    final ownerA = OwnerContext.authenticated(ownerId: 'user-a');
    final ownerProvider = _StaticOwnerProvider(ownerA);
    final idGen = UuidV4Generator();
    final cloud = _InMemoryCloudGateway();
    final db = AppDatabase(NativeDatabase.memory());

    final pantry = DriftPantryRepository(
      database: db,
      ownerContextProvider: ownerProvider,
      idGenerator: idGen,
    );
    final recipeRepo = DriftRecipeRepository(
      database: db,
      ownerContextProvider: ownerProvider,
      idGenerator: idGen,
    );
    final mealRepo = DriftMealPlanRepository(
      database: db,
      ownerContextProvider: ownerProvider,
      idGenerator: idGen,
    );
    final outboxRepo = DriftOutboxRepository(
      database: db,
      ownerContextProvider: ownerProvider,
      idGenerator: idGen,
    );
    final store = DriftSyncStore(db);
    final engine = SyncEngine(
      outboxRepository: outboxRepo,
      remoteGateway: cloud,
      readCursor: store.readCursor,
      applyPull: store.applyPull,
    );

    final egg = await pantry.createIngredient(
      name: 'Trứng gà',
      defaultUnit: MeasurementUnit.fruit,
    );
    await pantry.addLot(
      ingredientId: egg.id,
      quantity: ExactQuantity.fromDecimal(4, MeasurementUnit.fruit),
    );
    final dish = await recipeRepo.createRecipe(
      RecipeDraft(
        name: 'Trứng chiên',
        baseServings: 2,
        ingredients: [
          RecipeIngredientDraft(
            ingredientId: egg.id,
            displayName: egg.name,
            quantity: ExactQuantity.fromDecimal(3, MeasurementUnit.fruit),
          ),
        ],
        steps: ['Chiên trứng'],
      ),
    );
    final meal = await mealRepo.addMealEntry(
      mealDate: LocalDate(2026, 12, 10),
      mealSlot: MealSlot.dinner,
      recipe: dish,
    );

    // Sync initial pantry/recipe/meal to cloud (cloud has 4 eggs).
    await engine.synchronize(ownerA);
    expect(cloud.pantryLots.single['quantity_millis'], 4000);

    // Client cooks 3 eggs offline (local lot = 1).
    final cookEvent = await mealRepo.confirmCooked(
      entryId: meal.id,
      today: LocalDate(2026, 12, 10),
      actualUsages: [
        ActualIngredientUsage(
          ingredientId: egg.id,
          displayName: egg.name,
          quantity: ExactQuantity.fromDecimal(3, MeasurementUnit.fruit),
        ),
      ],
    );
    expect((await pantry.listLots()).single.quantityMillis, 1000);

    // Push applies on server (cloud = 1), but response is lost!
    // Pull in the same sync reconciles processed_operations -> outbox accepted,
    // and both local & cloud remain at 1 egg with only ONE deduction in history.
    cloud.simulateLostResponseAfterApply = true;
    await engine.synchronize(ownerA);

    expect(cloud.pantryLots.single['quantity_millis'], 1000);
    expect((await pantry.listLots()).single.quantityMillis, 1000);
    expect(cloud.stockMovements, hasLength(1));

    final outboxEntry = await outboxRepo.findByOperationId(cookEvent.id);
    expect(outboxEntry?.status, OutboxStatus.accepted);

    // Re-pushing the same operationId keeps cloud stock at 1.
    final replay = await cloud.pushOperation(
      ownerId: ownerA.ownerId,
      entry: outboxEntry!,
    );
    expect(replay.outcome, SyncPushOutcome.accepted);
    expect(cloud.pantryLots.single['quantity_millis'], 1000);
    expect(cloud.stockMovements, hasLength(1));

    await db.close();
  });

  test('F04.4 two-client conflict: cancel branch, top-up + resubmit branch, and old ID replay guard', () async {
    Future<void> runScenario({required bool cancelBranch}) async {
      final cloud = _InMemoryCloudGateway();
      final idGen = UuidV4Generator();
      final ownerA = OwnerContext.authenticated(ownerId: 'user-a');

      final dbA = AppDatabase(NativeDatabase.memory());
      final dbB = AppDatabase(NativeDatabase.memory());
      try {
        final ownerProv = _StaticOwnerProvider(ownerA);
        final pantryA = DriftPantryRepository(
          database: dbA,
          ownerContextProvider: ownerProv,
          idGenerator: idGen,
        );
        final recipeA = DriftRecipeRepository(
          database: dbA,
          ownerContextProvider: ownerProv,
          idGenerator: idGen,
        );
        final mealA = DriftMealPlanRepository(
          database: dbA,
          ownerContextProvider: ownerProv,
          idGenerator: idGen,
        );
        final storeA = DriftSyncStore(dbA);
        final engineA = SyncEngine(
          outboxRepository: DriftOutboxRepository(
            database: dbA,
            ownerContextProvider: ownerProv,
            idGenerator: idGen,
          ),
          remoteGateway: cloud,
          readCursor: storeA.readCursor,
          applyPull: storeA.applyPull,
          onOperationRejected: storeA.reconcileRejectedOperation,
        );

        final pantryB = DriftPantryRepository(
          database: dbB,
          ownerContextProvider: ownerProv,
          idGenerator: idGen,
        );
        final mealB = DriftMealPlanRepository(
          database: dbB,
          ownerContextProvider: ownerProv,
          idGenerator: idGen,
        );
        final outboxB = DriftOutboxRepository(
          database: dbB,
          ownerContextProvider: ownerProv,
          idGenerator: idGen,
        );
        final storeB = DriftSyncStore(dbB);
        final engineB = SyncEngine(
          outboxRepository: outboxB,
          remoteGateway: cloud,
          readCursor: storeB.readCursor,
          applyPull: storeB.applyPull,
          onOperationRejected: storeB.reconcileRejectedOperation,
        );
        final reconcileB = DriftSyncReconciliationRepository(
          database: dbB,
          ownerContextProvider: ownerProv,
          idGenerator: idGen,
        );

        // Setup: 4 eggs, 2 dishes, both clients pull initial state.
        final egg = await pantryA.createIngredient(
          name: 'Trứng gà',
          defaultUnit: MeasurementUnit.fruit,
        );
        final lot = await pantryA.addLot(
          ingredientId: egg.id,
          quantity: ExactQuantity.fromDecimal(4, MeasurementUnit.fruit),
        );
        final dishA = await recipeA.createRecipe(
          RecipeDraft(
            name: 'Trứng ốp la',
            baseServings: 1,
            ingredients: [
              RecipeIngredientDraft(
                ingredientId: egg.id,
                displayName: egg.name,
                quantity: ExactQuantity.fromDecimal(3, MeasurementUnit.fruit),
              ),
            ],
            steps: ['Chiên trứng'],
          ),
        );
        final dishB = await recipeA.createRecipe(
          RecipeDraft(
            name: 'Trứng luộc',
            baseServings: 1,
            ingredients: [
              RecipeIngredientDraft(
                ingredientId: egg.id,
                displayName: egg.name,
                quantity: ExactQuantity.fromDecimal(3, MeasurementUnit.fruit),
              ),
            ],
            steps: ['Luộc trứng'],
          ),
        );
        final entryA = await mealA.addMealEntry(
          mealDate: LocalDate(2026, 12, 10),
          mealSlot: MealSlot.breakfast,
          recipe: dishA,
        );
        final entryB = await mealA.addMealEntry(
          mealDate: LocalDate(2026, 12, 10),
          mealSlot: MealSlot.lunch,
          recipe: dishB,
        );

        await engineA.synchronize(ownerA);
        await engineB.synchronize(ownerA);
        expect((await pantryB.listLots()).single.quantityMillis, 4000);

        // Client A offline cooks 3 eggs -> syncs first -> cloud has 1 egg.
        await mealA.confirmCooked(
          entryId: entryA.id,
          actualUsages: [
            ActualIngredientUsage(
              ingredientId: egg.id,
              displayName: egg.name,
              quantity: ExactQuantity.fromDecimal(3, MeasurementUnit.fruit),
            ),
          ],
        );
        await engineA.synchronize(ownerA);
        expect(cloud.pantryLots.single['quantity_millis'], 1000);

        // Client B offline cooks 3 eggs (different dish) + offline undo attempt.
        final rejectedEventB = await mealB.confirmCooked(
          entryId: entryB.id,
          actualUsages: [
            ActualIngredientUsage(
              ingredientId: egg.id,
              displayName: egg.name,
              quantity: ExactQuantity.fromDecimal(3, MeasurementUnit.fruit),
            ),
          ],
        );
        await mealB.undoCooked(entryB.id);

        // Sync B: rejected by server, stock rebuilt to 1, mealB = needsSyncResolution.
        final snapB = await engineB.synchronize(ownerA);
        expect(snapB.runState, SyncRunState.needsAttention);
        expect(snapB.rejectedCount, 1);
        expect((await pantryB.listLots()).single.quantityMillis, 1000);

        final entryBAfterReject = await mealB.findById(entryB.id);
        expect(
          entryBAfterReject?.cookingStatus,
          MealCookingStatus.needsSyncResolution,
        );

        // Guard: cannot tap confirmCooked again while unresolved.
        await expectLater(
          () => mealB.confirmCooked(
            entryId: entryB.id,
            actualUsages: [
              ActualIngredientUsage(
                ingredientId: egg.id,
                displayName: egg.name,
                quantity: ExactQuantity.fromDecimal(1, MeasurementUnit.fruit),
              ),
            ],
          ),
          throwsA(isA<ConflictFailure>()),
        );

        final conflicts = await reconcileB.listConflicts();
        expect(conflicts, hasLength(1));
        expect(conflicts.single.hasDependentOperations, isTrue);
        expect(
          conflicts.single.ingredients.single.requestedQuantity.millis,
          3000,
        );
        expect(
          conflicts.single.ingredients.single.availableQuantity.millis,
          1000,
        );
        expect(conflicts.single.ingredients.single.isSufficient, isFalse);

        if (cancelBranch) {
          // Branch (a): Cancel rejected cooking -> meal returns to planned,
          // stock stays 1, dependent undo is resolved without hitting server.
          await reconcileB.cancelRejectedCooking(rejectedEventB.id);
          expect((await pantryB.listLots()).single.quantityMillis, 1000);
          expect(
            (await mealB.findById(entryB.id))?.cookingStatus,
            MealCookingStatus.planned,
          );
          expect(await reconcileB.listConflicts(), isEmpty);
          await engineB.synchronize(ownerA);
          expect(cloud.pantryLots.single['quantity_millis'], 1000);
        } else {
          // Branch (b): Top up +2 eggs (1 -> 3), then resubmit 3 with NEW ID.
          await pantryB.updateLot(
            lotId: lot.id,
            quantity: ExactQuantity.fromDecimal(3, MeasurementUnit.fruit),
          );
          final newEvent = await reconcileB.resubmitRejectedCooking(
            rejectedOperationId: rejectedEventB.id,
            adjustedUsages: [
              ActualIngredientUsage(
                ingredientId: egg.id,
                displayName: egg.name,
                quantity: ExactQuantity.fromDecimal(3, MeasurementUnit.fruit),
              ),
            ],
          );
          expect(newEvent.id, isNot(rejectedEventB.id));
          expect((await pantryB.listLots()).single.quantityMillis, 0);

          // Sync pushes lot update first (1 -> 3), then new cook_confirm (3 -> 0).
          final finalSnap = await engineB.synchronize(ownerA);
          expect(finalSnap.runState, SyncRunState.idle);
          expect(finalSnap.rejectedCount, 0);
          expect(cloud.pantryLots.single['quantity_millis'], 0);
          expect((await pantryB.listLots()).single.quantityMillis, 0);

          // Re-pushing old rejected operationId must still be rejected and NOT deduct.
          final oldOutbox = await outboxB.findByOperationId(rejectedEventB.id);
          final oldReplay = await cloud.pushOperation(
            ownerId: ownerA.ownerId,
            entry: oldOutbox!,
          );
          expect(oldReplay.outcome, SyncPushOutcome.rejected);
          expect(cloud.pantryLots.single['quantity_millis'], 0);
        }
      } finally {
        await dbA.close();
        await dbB.close();
      }
    }

    await runScenario(cancelBranch: true);
    await runScenario(cancelBranch: false);
  });

  test(
    'F04.4 account switch isolates outbox and conflicts per owner',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final cloud = _InMemoryCloudGateway();
      final idGen = UuidV4Generator();
      var currentOwner = OwnerContext.authenticated(ownerId: 'user-1');

      final ownerProv = _MutableOwnerProvider(() => currentOwner);
      final pantry = DriftPantryRepository(
        database: db,
        ownerContextProvider: ownerProv,
        idGenerator: idGen,
      );
      final outbox = DriftOutboxRepository(
        database: db,
        ownerContextProvider: ownerProv,
        idGenerator: idGen,
      );
      final store = DriftSyncStore(db);
      final engine = SyncEngine(
        outboxRepository: outbox,
        remoteGateway: cloud,
        readCursor: store.readCursor,
        applyPull: store.applyPull,
      );

      // Owner 1 creates offline data.
      await pantry.createIngredient(
        name: 'Bơ',
        defaultUnit: MeasurementUnit.gram,
      );
      expect(await outbox.listPending(), hasLength(1));

      // Switch to Owner 2 offline/online -> Owner 2 sees 0 pending & pushes nothing for Owner 1.
      currentOwner = OwnerContext.authenticated(ownerId: 'user-2');
      expect(await outbox.listPending(), isEmpty);
      expect(await pantry.listIngredients(), isEmpty);

      await engine.synchronize(currentOwner);
      expect(cloud.pushedOrder, isEmpty);
    },
  );

  test('F04.3 regression: unit-aware cook_confirm (kg lot - g usage), unit change before undo, and cook_undo', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final cloud = _InMemoryCloudGateway();
    final idGen = UuidV4Generator();
    final owner = OwnerContext.authenticated(ownerId: 'user-unit');
    final ownerProv = _StaticOwnerProvider(owner);

    final pantry = DriftPantryRepository(
      database: db,
      ownerContextProvider: ownerProv,
      idGenerator: idGen,
    );
    final recipeRepo = DriftRecipeRepository(
      database: db,
      ownerContextProvider: ownerProv,
      idGenerator: idGen,
    );
    final mealRepo = DriftMealPlanRepository(
      database: db,
      ownerContextProvider: ownerProv,
      idGenerator: idGen,
    );
    final store = DriftSyncStore(db);
    final engine = SyncEngine(
      outboxRepository: DriftOutboxRepository(
        database: db,
        ownerContextProvider: ownerProv,
        idGenerator: idGen,
      ),
      remoteGateway: cloud,
      readCursor: store.readCursor,
      applyPull: store.applyPull,
      onOperationRejected: store.reconcileRejectedOperation,
    );

    final flour = await pantry.createIngredient(
      name: 'Bột mì',
      defaultUnit: MeasurementUnit.gram,
    );
    final lot = await pantry.addLot(
      ingredientId: flour.id,
      quantity: ExactQuantity.fromDecimal(1, MeasurementUnit.kilogram),
    );
    final cake = await recipeRepo.createRecipe(
      RecipeDraft(
        name: 'Bánh mì',
        baseServings: 1,
        ingredients: [
          RecipeIngredientDraft(
            ingredientId: flour.id,
            displayName: flour.name,
            quantity: ExactQuantity.fromDecimal(200, MeasurementUnit.gram),
          ),
        ],
        steps: ['Nhào bột'],
      ),
    );
    final meal = await mealRepo.addMealEntry(
      mealDate: LocalDate(2026, 12, 10),
      mealSlot: MealSlot.breakfast,
      recipe: cake,
    );

    await engine.synchronize(owner);
    expect(cloud.pantryLots.single['quantity_millis'], 1000);
    expect(cloud.pantryLots.single['unit'], 'kg');

    // Cook 200 g from 1 kg lot -> 0.8 kg (800 millis in kg).
    await mealRepo.confirmCooked(
      entryId: meal.id,
      actualUsages: [
        ActualIngredientUsage(
          ingredientId: flour.id,
          displayName: flour.name,
          quantity: ExactQuantity.fromDecimal(200, MeasurementUnit.gram),
        ),
      ],
    );
    final cookSnap = await engine.synchronize(owner);
    expect(cookSnap.runState, SyncRunState.idle);
    expect(cloud.pantryLots.single['quantity_millis'], 800);
    expect(cloud.pantryLots.single['unit'], 'kg');

    // User changes lot unit to 800 g (stock_adjust with unit) before undo.
    await pantry.updateLot(
      lotId: lot.id,
      quantity: ExactQuantity.fromDecimal(800, MeasurementUnit.gram),
    );
    await engine.synchronize(owner);
    expect(cloud.pantryLots.single['quantity_millis'], 800000);
    expect(cloud.pantryLots.single['unit'], 'g');

    // Undo restores 200 g -> 1000 g (1000000 millis in g).
    await mealRepo.undoCooked(meal.id);
    final undoSnap = await engine.synchronize(owner);
    expect(undoSnap.runState, SyncRunState.idle);
    expect(cloud.pantryLots.single['quantity_millis'], 1000000);
    expect(cloud.pantryLots.single['unit'], 'g');
    expect((await pantry.listLots()).single.quantityMillis, 1000000);
    expect((await pantry.listLots()).single.unit, MeasurementUnit.gram);
  });

  test('F04.4 regression: applyPull reapplies pending cook_confirm and pending cook_undo exactly once with unit conversion', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final idGen = UuidV4Generator();
    final owner = OwnerContext.authenticated(ownerId: 'user-reapply');
    final ownerProv = _StaticOwnerProvider(owner);

    final pantry = DriftPantryRepository(
      database: db,
      ownerContextProvider: ownerProv,
      idGenerator: idGen,
    );
    final recipeRepo = DriftRecipeRepository(
      database: db,
      ownerContextProvider: ownerProv,
      idGenerator: idGen,
    );
    final mealRepo = DriftMealPlanRepository(
      database: db,
      ownerContextProvider: ownerProv,
      idGenerator: idGen,
    );
    final outbox = DriftOutboxRepository(
      database: db,
      ownerContextProvider: ownerProv,
      idGenerator: idGen,
    );
    final store = DriftSyncStore(db);

    final sugar = await pantry.createIngredient(
      name: 'Đường',
      defaultUnit: MeasurementUnit.gram,
    );
    final lot = await pantry.addLot(
      ingredientId: sugar.id,
      quantity: ExactQuantity.fromDecimal(1, MeasurementUnit.kilogram),
    );
    final tea = await recipeRepo.createRecipe(
      RecipeDraft(
        name: 'Trà đường',
        baseServings: 1,
        ingredients: [
          RecipeIngredientDraft(
            ingredientId: sugar.id,
            displayName: sugar.name,
            quantity: ExactQuantity.fromDecimal(200, MeasurementUnit.gram),
          ),
        ],
        steps: ['Pha trà'],
      ),
    );
    final meal = await mealRepo.addMealEntry(
      mealDate: LocalDate(2026, 12, 10),
      mealSlot: MealSlot.lunch,
      recipe: tea,
    );

    for (final op in await outbox.listAll()) {
      await outbox.markStatus(
        operationId: op.operationId,
        status: OutboxStatus.accepted,
      );
    }

    // 1. Pending cook_confirm (-200 g) while pull brings server lot = 1.5 kg.
    final cookEvent = await mealRepo.confirmCooked(
      entryId: meal.id,
      actualUsages: [
        ActualIngredientUsage(
          ingredientId: sugar.id,
          displayName: sugar.name,
          quantity: ExactQuantity.fromDecimal(200, MeasurementUnit.gram),
        ),
      ],
    );

    final nowIso = DateTime.now().toUtc().toIso8601String();
    await store.applyPull(
      ownerId: owner.ownerId,
      activeLocalAggregateIds: {cookEvent.id},
      bundle: SyncPullBundle(
        ingredients: const [],
        pantryLots: [
          {
            'id': lot.id,
            'owner_id': owner.ownerId,
            'ingredient_id': sugar.id,
            'quantity_millis': 1500, // 1.5 kg on server
            'unit': 'kg',
            'expiry_date_iso': null,
            'has_history': true,
            'version': 2,
            'is_deleted': false,
            'created_at': nowIso,
            'updated_at': nowIso,
          },
        ],
        recipes: const [],
        recipeIngredients: const [],
        recipeSteps: const [],
        mealEntries: const [],
        nextCursorIso: nowIso,
      ),
    );

    // 1.5 kg - 200 g applied ONCE -> 1.3 kg (1300 millis in kg).
    final lotAfterCookPull = (await pantry.listLots()).single;
    expect(lotAfterCookPull.quantityMillis, 1300);
    expect(lotAfterCookPull.unit, MeasurementUnit.kilogram);

    // 2. Mark cook_confirm accepted, then undoCooked offline (pending cook_undo
    // with restoredLots: 200 g) while pull brings server lot = 1.3 kg.
    await outbox.markStatus(
      operationId: cookEvent.id,
      status: OutboxStatus.accepted,
    );
    final undoEvent = await mealRepo.undoCooked(meal.id);

    await store.applyPull(
      ownerId: owner.ownerId,
      activeLocalAggregateIds: {undoEvent.id},
      bundle: SyncPullBundle(
        ingredients: const [],
        pantryLots: [
          {
            'id': lot.id,
            'owner_id': owner.ownerId,
            'ingredient_id': sugar.id,
            'quantity_millis': 1300, // 1.3 kg on server
            'unit': 'kg',
            'expiry_date_iso': null,
            'has_history': true,
            'version': 3,
            'is_deleted': false,
            'created_at': nowIso,
            'updated_at': nowIso,
          },
        ],
        recipes: const [],
        recipeIngredients: const [],
        recipeSteps: const [],
        mealEntries: const [],
        nextCursorIso: nowIso,
      ),
    );

    // 1.3 kg + 200 g applied ONCE -> 1.5 kg (1500 millis in kg).
    final lotAfterUndoPull = (await pantry.listLots()).single;
    expect(lotAfterUndoPull.quantityMillis, 1500);
    expect(lotAfterUndoPull.unit, MeasurementUnit.kilogram);
  });

  test('F04.3 regression: unit-aware cook_confirm (kg lot - g usage), unit change before undo, and cook_undo', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final cloud = _InMemoryCloudGateway();
    final idGen = UuidV4Generator();
    final owner = OwnerContext.authenticated(ownerId: 'user-unit');
    final ownerProv = _StaticOwnerProvider(owner);

    final pantry = DriftPantryRepository(
      database: db,
      ownerContextProvider: ownerProv,
      idGenerator: idGen,
    );
    final recipeRepo = DriftRecipeRepository(
      database: db,
      ownerContextProvider: ownerProv,
      idGenerator: idGen,
    );
    final mealRepo = DriftMealPlanRepository(
      database: db,
      ownerContextProvider: ownerProv,
      idGenerator: idGen,
    );
    final store = DriftSyncStore(db);
    final engine = SyncEngine(
      outboxRepository: DriftOutboxRepository(
        database: db,
        ownerContextProvider: ownerProv,
        idGenerator: idGen,
      ),
      remoteGateway: cloud,
      readCursor: store.readCursor,
      applyPull: store.applyPull,
      onOperationRejected: store.reconcileRejectedOperation,
    );

    final flour = await pantry.createIngredient(
      name: 'Bột mì',
      defaultUnit: MeasurementUnit.gram,
    );
    final lot = await pantry.addLot(
      ingredientId: flour.id,
      quantity: ExactQuantity.fromDecimal(1, MeasurementUnit.kilogram),
    );
    final cake = await recipeRepo.createRecipe(
      RecipeDraft(
        name: 'Bánh mì',
        baseServings: 1,
        ingredients: [
          RecipeIngredientDraft(
            ingredientId: flour.id,
            displayName: flour.name,
            quantity: ExactQuantity.fromDecimal(200, MeasurementUnit.gram),
          ),
        ],
        steps: ['Nhào bột'],
      ),
    );
    final meal = await mealRepo.addMealEntry(
      mealDate: LocalDate(2026, 12, 10),
      mealSlot: MealSlot.breakfast,
      recipe: cake,
    );

    await engine.synchronize(owner);
    expect(cloud.pantryLots.single['quantity_millis'], 1000);
    expect(cloud.pantryLots.single['unit'], 'kg');

    // Cook 200 g from 1 kg lot -> 0.8 kg (800 millis in kg).
    await mealRepo.confirmCooked(
      entryId: meal.id,
      actualUsages: [
        ActualIngredientUsage(
          ingredientId: flour.id,
          displayName: flour.name,
          quantity: ExactQuantity.fromDecimal(200, MeasurementUnit.gram),
        ),
      ],
    );
    final cookSnap = await engine.synchronize(owner);
    expect(cookSnap.runState, SyncRunState.idle);
    expect(cloud.pantryLots.single['quantity_millis'], 800);
    expect(cloud.pantryLots.single['unit'], 'kg');

    // User changes lot unit to 800 g (stock_adjust with unit) before undo.
    await pantry.updateLot(
      lotId: lot.id,
      quantity: ExactQuantity.fromDecimal(800, MeasurementUnit.gram),
    );
    await engine.synchronize(owner);
    expect(cloud.pantryLots.single['quantity_millis'], 800000);
    expect(cloud.pantryLots.single['unit'], 'g');

    // Undo restores 200 g -> 1000 g (1000000 millis in g).
    await mealRepo.undoCooked(meal.id);
    final undoSnap = await engine.synchronize(owner);
    expect(undoSnap.runState, SyncRunState.idle);
    expect(cloud.pantryLots.single['quantity_millis'], 1000000);
    expect(cloud.pantryLots.single['unit'], 'g');
    expect((await pantry.listLots()).single.quantityMillis, 1000000);
    expect((await pantry.listLots()).single.unit, MeasurementUnit.gram);
  });

  test('F04.4 regression: applyPull reapplies pending cook_confirm and pending cook_undo exactly once with unit conversion', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final idGen = UuidV4Generator();
    final owner = OwnerContext.authenticated(ownerId: 'user-reapply');
    final ownerProv = _StaticOwnerProvider(owner);

    final pantry = DriftPantryRepository(
      database: db,
      ownerContextProvider: ownerProv,
      idGenerator: idGen,
    );
    final recipeRepo = DriftRecipeRepository(
      database: db,
      ownerContextProvider: ownerProv,
      idGenerator: idGen,
    );
    final mealRepo = DriftMealPlanRepository(
      database: db,
      ownerContextProvider: ownerProv,
      idGenerator: idGen,
    );
    final outbox = DriftOutboxRepository(
      database: db,
      ownerContextProvider: ownerProv,
      idGenerator: idGen,
    );
    final store = DriftSyncStore(db);

    final sugar = await pantry.createIngredient(
      name: 'Đường',
      defaultUnit: MeasurementUnit.gram,
    );
    final lot = await pantry.addLot(
      ingredientId: sugar.id,
      quantity: ExactQuantity.fromDecimal(1, MeasurementUnit.kilogram),
    );
    final tea = await recipeRepo.createRecipe(
      RecipeDraft(
        name: 'Trà đường',
        baseServings: 1,
        ingredients: [
          RecipeIngredientDraft(
            ingredientId: sugar.id,
            displayName: sugar.name,
            quantity: ExactQuantity.fromDecimal(200, MeasurementUnit.gram),
          ),
        ],
        steps: ['Pha trà'],
      ),
    );
    final meal = await mealRepo.addMealEntry(
      mealDate: LocalDate(2026, 12, 10),
      mealSlot: MealSlot.lunch,
      recipe: tea,
    );

    for (final op in await outbox.listAll()) {
      await outbox.markStatus(
        operationId: op.operationId,
        status: OutboxStatus.accepted,
      );
    }

    // 1. Pending cook_confirm (-200 g) while pull brings server lot = 1.5 kg.
    final cookEvent = await mealRepo.confirmCooked(
      entryId: meal.id,
      actualUsages: [
        ActualIngredientUsage(
          ingredientId: sugar.id,
          displayName: sugar.name,
          quantity: ExactQuantity.fromDecimal(200, MeasurementUnit.gram),
        ),
      ],
    );

    final nowIso = DateTime.now().toUtc().toIso8601String();
    await store.applyPull(
      ownerId: owner.ownerId,
      activeLocalAggregateIds: {cookEvent.id},
      bundle: SyncPullBundle(
        ingredients: const [],
        pantryLots: [
          {
            'id': lot.id,
            'owner_id': owner.ownerId,
            'ingredient_id': sugar.id,
            'quantity_millis': 1500, // 1.5 kg on server
            'unit': 'kg',
            'expiry_date_iso': null,
            'has_history': true,
            'version': 2,
            'is_deleted': false,
            'created_at': nowIso,
            'updated_at': nowIso,
          },
        ],
        recipes: const [],
        recipeIngredients: const [],
        recipeSteps: const [],
        mealEntries: const [],
        nextCursorIso: nowIso,
      ),
    );

    // 1.5 kg - 200 g applied ONCE -> 1.3 kg (1300 millis in kg).
    final lotAfterCookPull = (await pantry.listLots()).single;
    expect(lotAfterCookPull.quantityMillis, 1300);
    expect(lotAfterCookPull.unit, MeasurementUnit.kilogram);

    // 2. Mark cook_confirm accepted, then undoCooked offline (pending cook_undo
    // with restoredLots: 200 g) while pull brings server lot = 1.3 kg.
    await outbox.markStatus(
      operationId: cookEvent.id,
      status: OutboxStatus.accepted,
    );
    final undoEvent = await mealRepo.undoCooked(meal.id);

    await store.applyPull(
      ownerId: owner.ownerId,
      activeLocalAggregateIds: {undoEvent.id},
      bundle: SyncPullBundle(
        ingredients: const [],
        pantryLots: [
          {
            'id': lot.id,
            'owner_id': owner.ownerId,
            'ingredient_id': sugar.id,
            'quantity_millis': 1300, // 1.3 kg on server
            'unit': 'kg',
            'expiry_date_iso': null,
            'has_history': true,
            'version': 3,
            'is_deleted': false,
            'created_at': nowIso,
            'updated_at': nowIso,
          },
        ],
        recipes: const [],
        recipeIngredients: const [],
        recipeSteps: const [],
        mealEntries: const [],
        nextCursorIso: nowIso,
      ),
    );

    // 1.3 kg + 200 g applied ONCE -> 1.5 kg (1500 millis in kg).
    final lotAfterUndoPull = (await pantry.listLots()).single;
    expect(lotAfterUndoPull.quantityMillis, 1500);
    expect(lotAfterUndoPull.unit, MeasurementUnit.kilogram);
  });
}

class _MutableOwnerProvider implements OwnerContextProvider {
  _MutableOwnerProvider(this._getter);

  final OwnerContext? Function() _getter;

  @override
  OwnerContext? get currentOwner => _getter();

  @override
  OwnerContext requireOwner() => _getter()!;

  @override
  Stream<OwnerContext?> watchOwner() => Stream.value(_getter());
}
