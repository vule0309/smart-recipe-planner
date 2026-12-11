import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_recipe_planner/core/config/supabase_config.dart';
import 'package:smart_recipe_planner/core/database/app_database.dart';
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
import 'package:smart_recipe_planner/features/sync/data/supabase_sync_gateway.dart';
import 'package:smart_recipe_planner/features/sync/domain/sync_engine.dart';
import 'package:smart_recipe_planner/features/sync/domain/outbox_entry.dart';
import 'package:smart_recipe_planner/features/sync/domain/sync_remote_gateway.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

class _StaticOwnerProvider implements OwnerContextProvider {
  _StaticOwnerProvider(this.currentOwner);

  @override
  final OwnerContext? currentOwner;

  @override
  OwnerContext requireOwner() => currentOwner!;

  @override
  Stream<OwnerContext?> watchOwner() => Stream.value(currentOwner);
}

void main() {
  const runLiveTests = bool.fromEnvironment('RUN_SUPABASE_LIVE_SYNC_TESTS');
  final skipLiveTests = SupabaseConfig.isConfigured && runLiveTests
      ? false
      : 'Requires local Supabase test project config and '
            '--dart-define=RUN_SUPABASE_LIVE_SYNC_TESTS=true';

  test(
    'live two-way CRUD + soft-delete + idempotent retry on real Supabase',
    () async {
      final client = sb.SupabaseClient(
        SupabaseConfig.url,
        SupabaseConfig.anonKey,
        authOptions: const sb.AuthClientOptions(
          authFlowType: sb.AuthFlowType.implicit,
        ),
      );
      final ts = DateTime.now().toUtc().millisecondsSinceEpoch;
      final email = 'srp.f042.$ts@gmail.com';
      final password = 'SrpAa1!${UuidV4Generator().nextId()}';

      final authRes = await client.auth.signUp(
        email: email,
        password: password,
      );
      final userId = authRes.user?.id;
      expect(userId, isNotNull);
      expect(authRes.session, isNotNull);

      final owner = OwnerContext.authenticated(ownerId: userId!);
      final ownerProvider = _StaticOwnerProvider(owner);
      final idGen = UuidV4Generator();
      final gateway = SupabaseSyncGateway(client);

      final db1 = AppDatabase(NativeDatabase.memory());
      final db2 = AppDatabase(NativeDatabase.memory());
      addTearDown(() async {
        await db1.close();
        await db2.close();
        client.dispose();
      });

      final pantry1 = DriftPantryRepository(
        database: db1,
        ownerContextProvider: ownerProvider,
        idGenerator: idGen,
      );
      final recipe1 = DriftRecipeRepository(
        database: db1,
        ownerContextProvider: ownerProvider,
        idGenerator: idGen,
      );
      final meal1 = DriftMealPlanRepository(
        database: db1,
        ownerContextProvider: ownerProvider,
        idGenerator: idGen,
      );
      final outbox1 = DriftOutboxRepository(
        database: db1,
        ownerContextProvider: ownerProvider,
        idGenerator: idGen,
      );
      final store1 = DriftSyncStore(db1);
      final engine1 = SyncEngine(
        outboxRepository: outbox1,
        remoteGateway: gateway,
        readCursor: store1.readCursor,
        applyPull: store1.applyPull,
      );

      // 1. Offline CRUD on Client 1.
      final mushroom = await pantry1.createIngredient(
        name: 'Nấm rơm $ts',
        defaultUnit: MeasurementUnit.gram,
      );
      final lot = await pantry1.addLot(
        ingredientId: mushroom.id,
        quantity: ExactQuantity.fromDecimal(300, MeasurementUnit.gram),
        expiryDate: LocalDate(2026, 12, 20),
      );
      final soup = await recipe1.createRecipe(
        RecipeDraft(
          name: 'Canh nấm $ts',
          baseServings: 2,
          estimatedMinutes: 15,
          ingredients: [
            RecipeIngredientDraft(
              ingredientId: mushroom.id,
              displayName: mushroom.name,
              quantity: ExactQuantity.fromDecimal(150, MeasurementUnit.gram),
            ),
          ],
          steps: ['Nấu sôi canh nấm'],
        ),
      );
      final meal = await meal1.addMealEntry(
        mealDate: LocalDate(2026, 12, 10),
        mealSlot: MealSlot.dinner,
        recipe: soup,
      );

      // 2. Push to real Supabase.
      final snap1 = await engine1.synchronize(owner);
      expect(snap1.runState, SyncRunState.idle);
      expect(snap1.totalUnsynced, 0);

      // 3. Idempotent retry: re-pushing same operationId must still succeed.
      final firstOp = (await outbox1.listAll()).first;
      final retryRes = await gateway.pushOperation(
        ownerId: userId,
        entry: firstOp,
      );
      expect(retryRes.outcome, SyncPushOutcome.accepted);

      // 4. Client 2 pulls all 4 records from real Supabase.
      final store2 = DriftSyncStore(db2);
      final outbox2 = DriftOutboxRepository(
        database: db2,
        ownerContextProvider: ownerProvider,
        idGenerator: idGen,
      );
      final engine2 = SyncEngine(
        outboxRepository: outbox2,
        remoteGateway: gateway,
        readCursor: store2.readCursor,
        applyPull: store2.applyPull,
      );
      final snap2 = await engine2.synchronize(owner);
      expect(snap2.runState, SyncRunState.idle);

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

      expect(await pantry2.findIngredientById(mushroom.id), isNotNull);
      expect(await pantry2.listLots(ingredientId: mushroom.id), hasLength(1));
      final pulledRecipe = await recipe2.findById(soup.id);
      expect(pulledRecipe, isNotNull);
      expect(pulledRecipe!.ingredients, hasLength(1));
      expect(pulledRecipe.steps, hasLength(1));
      expect(await meal2.findById(meal.id), isNotNull);

      // 5. Soft-delete lot and recipe on Client 1 -> sync -> pull on Client 2.
      await pantry1.removeOrZeroLot(lot.id);
      await recipe1.deleteRecipe(soup.id);
      final snap1Del = await engine1.synchronize(owner);
      expect(snap1Del.totalUnsynced, 0);

      await engine2.synchronize(owner);
      expect(await pantry2.listLots(ingredientId: mushroom.id), isEmpty);
      expect(await recipe2.findById(soup.id), isNull);

      // Reproduce legacy starter-reference failures using this test account.
      await pantry1.ensureStarterCatalog();
      final pork = (await pantry1.listIngredients()).firstWhere(
        (i) => i.id.endsWith('_pork'),
      );
      final starterLot = await pantry1.addLot(
        ingredientId: pork.id,
        quantity: ExactQuantity.fromDecimal(1000, MeasurementUnit.gram),
      );
      final starterDish = await recipe1.createRecipe(
        RecipeDraft(
          name: 'Starter repair $ts',
          baseServings: 2,
          ingredients: [
            RecipeIngredientDraft(
              ingredientId: pork.id,
              displayName: pork.name,
              quantity: ExactQuantity.fromDecimal(200, MeasurementUnit.gram),
            ),
            RecipeIngredientDraft(
              ingredientId: mushroom.id,
              displayName: mushroom.name,
              quantity: ExactQuantity.fromDecimal(50, MeasurementUnit.gram),
            ),
          ],
          steps: ['Prepare', 'Cook'],
        ),
      );
      await expectLater(
        client.from('pantry_lots').insert({
          'id': starterLot.id,
          'owner_id': userId,
          'ingredient_id': pork.id,
          'quantity_millis': 1000000,
          'unit': 'g',
        }),
        throwsA(
          isA<sb.PostgrestException>().having(
            (e) => e.code,
            'RLS code',
            '42501',
          ),
        ),
      );
      await client.from('recipes').insert({
        'id': starterDish.id,
        'owner_id': userId,
        'name': starterDish.name,
        'base_servings': 2,
        'source': 'manual',
      });
      await expectLater(
        client.from('recipe_ingredients').insert({
          'id': starterDish.ingredients.first.id,
          'owner_id': userId,
          'recipe_id': starterDish.id,
          'ingredient_id': pork.id,
          'display_name': pork.name,
          'sort_order': 0,
        }),
        throwsA(isA<sb.PostgrestException>()),
      );
      final legacy = (await outbox1.listAll())
          .where(
            (op) =>
                op.aggregateId == starterLot.id ||
                op.aggregateId == starterDish.id,
          )
          .toList();
      for (final op in legacy) {
        await outbox1.markStatus(
          operationId: op.operationId,
          status: OutboxStatus.rejected,
          errorCode: op.aggregateType == 'recipe' ? '23503' : '42501',
        );
      }
      await recipe1.updateRecipe(
        starterDish.id,
        RecipeDraft(
          name: 'Latest starter repair $ts',
          baseServings: 2,
          ingredients: starterDish.ingredients
              .map(
                (item) => RecipeIngredientDraft(
                  ingredientId: item.ingredientId,
                  displayName: item.displayName,
                  quantity: item.quantity,
                ),
              )
              .toList(),
          steps: ['Updated prepare', 'Updated cook'],
        ),
      );
      await store1.prepareReferenceRepairs(owner);
      await engine1.synchronize(owner);
      expect(await store1.completeReferenceRepairs(userId), 2);
      final healed = await engine1.synchronize(owner);
      expect(healed.rejectedCount, 0);
      expect(healed.totalUnsynced, 0);
      await engine2.synchronize(owner);
      final secondDeviceDish = (await recipe2.findById(starterDish.id))!;
      expect(secondDeviceDish.ingredients, hasLength(2));
      expect(secondDeviceDish.steps, hasLength(2));
      expect(secondDeviceDish.name, 'Latest starter repair $ts');
      expect(secondDeviceDish.steps.first.instruction, 'Updated prepare');
      expect(
        (await pantry2.listLots(ingredientId: pork.id)).single.quantityMillis,
        1000000,
      );
      final repairs = (await outbox1.listAll())
          .where(
            (op) =>
                !legacy.any((old) => old.operationId == op.operationId) &&
                (op.aggregateId == starterLot.id ||
                    op.aggregateId == starterDish.id),
          )
          .toList();
      for (final repair in repairs) {
        expect(
          (await gateway.pushOperation(ownerId: userId, entry: repair)).outcome,
          SyncPushOutcome.accepted,
        );
      }
      expect(
        (await client
            .from('recipe_ingredients')
            .select('id')
            .eq('recipe_id', starterDish.id)),
        hasLength(2),
      );
      expect(
        (await client
            .from('recipe_steps')
            .select('id')
            .eq('recipe_id', starterDish.id)),
        hasLength(2),
      );
      final replayedLot = await client
          .from('pantry_lots')
          .select('quantity_millis')
          .eq('id', starterLot.id)
          .single();
      expect(replayedLot['quantity_millis'], 1000000);
      await client.from('pantry_lots').delete().eq('id', starterLot.id);
      await client.from('recipes').delete().eq('id', starterDish.id);
      await client.from('ingredients').delete().eq('id', pork.id);

      // Cleanup remote rows for this test user.
      await client.from('meal_entries').delete().eq('id', meal.id);
      await client.from('pantry_lots').delete().eq('id', lot.id);
      await client.from('recipes').delete().eq('id', soup.id);
      await client.from('ingredients').delete().eq('id', mushroom.id);
      await client.from('processed_operations').delete().eq('owner_id', userId);
    },
    skip: skipLiveTests,
  );

  test('live F04.3 atomic rpc_sync_cook_confirm and rpc_sync_cook_undo with idempotent replay', () async {
    final client = sb.SupabaseClient(
      SupabaseConfig.url,
      SupabaseConfig.anonKey,
      authOptions: const sb.AuthClientOptions(
        authFlowType: sb.AuthFlowType.implicit,
      ),
    );
    final ts = DateTime.now().toUtc().millisecondsSinceEpoch;
    final email = 'srp.f043.$ts@gmail.com';
    final password = 'SrpAa1!${UuidV4Generator().nextId()}';

    final authRes = await client.auth.signUp(email: email, password: password);
    final userId = authRes.user?.id;
    expect(userId, isNotNull);
    expect(authRes.session, isNotNull);

    final owner = OwnerContext.authenticated(ownerId: userId!);
    final ownerProvider = _StaticOwnerProvider(owner);
    final idGen = UuidV4Generator();
    final gateway = SupabaseSyncGateway(client);

    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(() async {
      await db.close();
      client.dispose();
    });

    final pantryRepo = DriftPantryRepository(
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
      remoteGateway: gateway,
      readCursor: store.readCursor,
      applyPull: store.applyPull,
    );

    final egg = await pantryRepo.createIngredient(
      name: 'Trứng gà $ts',
      defaultUnit: MeasurementUnit.piece,
    );
    final lot = await pantryRepo.addLot(
      ingredientId: egg.id,
      quantity: ExactQuantity.fromDecimal(4, MeasurementUnit.piece),
    );
    final omelet = await recipeRepo.createRecipe(
      RecipeDraft(
        name: 'Trứng chiên $ts',
        baseServings: 2,
        estimatedMinutes: 10,
        ingredients: [
          RecipeIngredientDraft(
            ingredientId: egg.id,
            displayName: egg.name,
            quantity: ExactQuantity.fromDecimal(3, MeasurementUnit.piece),
          ),
        ],
        steps: ['Đánh trứng và chiên vàng'],
      ),
    );
    final meal = await mealRepo.addMealEntry(
      mealDate: LocalDate(2026, 12, 10),
      mealSlot: MealSlot.lunch,
      recipe: omelet,
    );

    final initSnap = await engine.synchronize(owner);
    expect(initSnap.runState, SyncRunState.idle);
    expect(initSnap.totalUnsynced, 0);

    // 1. Confirm cooked (deducts 3 from 4 -> 1 piece = 1000 scaled).
    final cookEvent = await mealRepo.confirmCooked(
      entryId: meal.id,
      actualUsages: [
        ActualIngredientUsage(
          ingredientId: egg.id,
          displayName: egg.name,
          quantity: ExactQuantity.fromDecimal(3, MeasurementUnit.piece),
        ),
      ],
    );
    final cookConfirmOp = (await outboxRepo.listAll()).firstWhere(
      (op) =>
          op.aggregateId == cookEvent.id && op.operationType == 'cook_confirm',
    );

    final cookSnap = await engine.synchronize(owner);
    expect(cookSnap.runState, SyncRunState.idle);
    expect(cookSnap.totalUnsynced, 0);

    final remoteLotAfterCook = await client
        .from('pantry_lots')
        .select('quantity_millis')
        .eq('id', lot.id)
        .single();
    expect(remoteLotAfterCook['quantity_millis'], 1000);

    // 2. Idempotent replay with the same operationId must keep 1000.
    final replayRes = await gateway.pushOperation(
      ownerId: userId,
      entry: cookConfirmOp,
    );
    expect(replayRes.outcome, SyncPushOutcome.accepted);

    final remoteLotAfterReplay = await client
        .from('pantry_lots')
        .select('quantity_millis')
        .eq('id', lot.id)
        .single();
    expect(remoteLotAfterReplay['quantity_millis'], 1000);

    // 3. Undo cooked (restores 3 -> 4 pieces = 4000 scaled).
    await mealRepo.undoCooked(meal.id);
    final undoSnap = await engine.synchronize(owner);
    expect(undoSnap.runState, SyncRunState.idle);
    expect(undoSnap.totalUnsynced, 0);

    final remoteLotAfterUndo = await client
        .from('pantry_lots')
        .select('quantity_millis')
        .eq('id', lot.id)
        .single();
    expect(remoteLotAfterUndo['quantity_millis'], 4000);

    // Cleanup remote records.
    await client.from('stock_movements').delete().eq('owner_id', userId);
    await client.from('cooking_events').delete().eq('owner_id', userId);
    await client.from('meal_entries').delete().eq('id', meal.id);
    await client.from('pantry_lots').delete().eq('id', lot.id);
    await client.from('recipes').delete().eq('id', omelet.id);
    await client.from('ingredients').delete().eq('id', egg.id);
    await client.from('processed_operations').delete().eq('owner_id', userId);
  }, skip: skipLiveTests);

  test('live F04.4 two-client conflict: A wins 4->1, B rejected, B tops up +2 and resubmits 3->0', () async {
    final client = sb.SupabaseClient(
      SupabaseConfig.url,
      SupabaseConfig.anonKey,
      authOptions: const sb.AuthClientOptions(
        authFlowType: sb.AuthFlowType.implicit,
      ),
    );
    final ts = DateTime.now().toUtc().millisecondsSinceEpoch;
    final email = 'srp.f044.$ts@gmail.com';
    final password = 'SrpAa1!${UuidV4Generator().nextId()}';

    final authRes = await client.auth.signUp(email: email, password: password);
    final userId = authRes.user?.id;
    expect(userId, isNotNull);
    expect(authRes.session, isNotNull);

    final owner = OwnerContext.authenticated(ownerId: userId!);
    final ownerProvider = _StaticOwnerProvider(owner);
    final idGen = UuidV4Generator();
    final gateway = SupabaseSyncGateway(client);

    final dbA = AppDatabase(NativeDatabase.memory());
    final dbB = AppDatabase(NativeDatabase.memory());
    addTearDown(() async {
      await dbA.close();
      await dbB.close();
      client.dispose();
    });

    final pantryA = DriftPantryRepository(
      database: dbA,
      ownerContextProvider: ownerProvider,
      idGenerator: idGen,
    );
    final recipeA = DriftRecipeRepository(
      database: dbA,
      ownerContextProvider: ownerProvider,
      idGenerator: idGen,
    );
    final mealA = DriftMealPlanRepository(
      database: dbA,
      ownerContextProvider: ownerProvider,
      idGenerator: idGen,
    );
    final storeA = DriftSyncStore(dbA);
    final engineA = SyncEngine(
      outboxRepository: DriftOutboxRepository(
        database: dbA,
        ownerContextProvider: ownerProvider,
        idGenerator: idGen,
      ),
      remoteGateway: gateway,
      readCursor: storeA.readCursor,
      applyPull: storeA.applyPull,
      onOperationRejected: storeA.reconcileRejectedOperation,
    );

    final pantryB = DriftPantryRepository(
      database: dbB,
      ownerContextProvider: ownerProvider,
      idGenerator: idGen,
    );
    final mealB = DriftMealPlanRepository(
      database: dbB,
      ownerContextProvider: ownerProvider,
      idGenerator: idGen,
    );
    final outboxB = DriftOutboxRepository(
      database: dbB,
      ownerContextProvider: ownerProvider,
      idGenerator: idGen,
    );
    final storeB = DriftSyncStore(dbB);
    final engineB = SyncEngine(
      outboxRepository: outboxB,
      remoteGateway: gateway,
      readCursor: storeB.readCursor,
      applyPull: storeB.applyPull,
      onOperationRejected: storeB.reconcileRejectedOperation,
    );
    final reconcileB = DriftSyncReconciliationRepository(
      database: dbB,
      ownerContextProvider: ownerProvider,
      idGenerator: idGen,
    );

    // 1. Setup 4 eggs & 2 dishes on A, sync to B.
    final egg = await pantryA.createIngredient(
      name: 'Trứng F044 $ts',
      defaultUnit: MeasurementUnit.piece,
    );
    final lot = await pantryA.addLot(
      ingredientId: egg.id,
      quantity: ExactQuantity.fromDecimal(4, MeasurementUnit.piece),
    );
    final dishA = await recipeA.createRecipe(
      RecipeDraft(
        name: 'Trứng A $ts',
        baseServings: 1,
        ingredients: [
          RecipeIngredientDraft(
            ingredientId: egg.id,
            displayName: egg.name,
            quantity: ExactQuantity.fromDecimal(3, MeasurementUnit.piece),
          ),
        ],
        steps: ['Chiên A'],
      ),
    );
    final dishB = await recipeA.createRecipe(
      RecipeDraft(
        name: 'Trứng B $ts',
        baseServings: 1,
        ingredients: [
          RecipeIngredientDraft(
            ingredientId: egg.id,
            displayName: egg.name,
            quantity: ExactQuantity.fromDecimal(3, MeasurementUnit.piece),
          ),
        ],
        steps: ['Luộc B'],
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

    await engineA.synchronize(owner);
    await engineB.synchronize(owner);

    // 2. Client A cooks 3 offline and syncs first -> cloud has 1 (1000 millis).
    await mealA.confirmCooked(
      entryId: entryA.id,
      actualUsages: [
        ActualIngredientUsage(
          ingredientId: egg.id,
          displayName: egg.name,
          quantity: ExactQuantity.fromDecimal(3, MeasurementUnit.piece),
        ),
      ],
    );
    await engineA.synchronize(owner);

    // 3. Client B cooks 3 offline and syncs -> rejected (insufficient_stock),
    // B rebuilds stock to 1 (1000) and mealB -> needsSyncResolution.
    final rejectedEventB = await mealB.confirmCooked(
      entryId: entryB.id,
      actualUsages: [
        ActualIngredientUsage(
          ingredientId: egg.id,
          displayName: egg.name,
          quantity: ExactQuantity.fromDecimal(3, MeasurementUnit.piece),
        ),
      ],
    );
    final rejectSnap = await engineB.synchronize(owner);
    expect(rejectSnap.runState, SyncRunState.needsAttention);
    expect(rejectSnap.rejectedCount, 1);
    expect((await pantryB.listLots()).single.quantityMillis, 1000);
    expect(
      (await mealB.findById(entryB.id))?.cookingStatus,
      MealCookingStatus.needsSyncResolution,
    );

    // 4. B tops up +2 eggs (1 -> 3) and resubmits 3 with a NEW operationId.
    await pantryB.updateLot(
      lotId: lot.id,
      quantity: ExactQuantity.fromDecimal(3, MeasurementUnit.piece),
    );
    final newEvent = await reconcileB.resubmitRejectedCooking(
      rejectedOperationId: rejectedEventB.id,
      adjustedUsages: [
        ActualIngredientUsage(
          ingredientId: egg.id,
          displayName: egg.name,
          quantity: ExactQuantity.fromDecimal(3, MeasurementUnit.piece),
        ),
      ],
    );
    expect(newEvent.id, isNot(rejectedEventB.id));

    final finalSnap = await engineB.synchronize(owner);
    expect(finalSnap.runState, SyncRunState.idle);
    expect(finalSnap.rejectedCount, 0);

    final remoteLot = await client
        .from('pantry_lots')
        .select('quantity_millis')
        .eq('id', lot.id)
        .single();
    expect(remoteLot['quantity_millis'], 0);

    // 5. Replaying the old rejected operationId must STILL be rejected and keep 0.
    final oldOutbox = await outboxB.findByOperationId(rejectedEventB.id);
    final oldReplay = await gateway.pushOperation(
      ownerId: userId,
      entry: oldOutbox!,
    );
    expect(oldReplay.outcome, SyncPushOutcome.rejected);

    // Cleanup remote records.
    await client.from('stock_movements').delete().eq('owner_id', userId);
    await client.from('cooking_events').delete().eq('owner_id', userId);
    await client.from('meal_entries').delete().eq('owner_id', userId);
    await client.from('pantry_lots').delete().eq('owner_id', userId);
    await client.from('recipes').delete().eq('owner_id', userId);
    await client.from('ingredients').delete().eq('owner_id', userId);
    await client.from('processed_operations').delete().eq('owner_id', userId);
  }, skip: skipLiveTests);

  test('live F04.3 unit-aware cook_confirm (1 kg - 200 g), unit change before undo, and cook_undo', () async {
    final client = sb.SupabaseClient(
      SupabaseConfig.url,
      SupabaseConfig.anonKey,
      authOptions: const sb.AuthClientOptions(
        authFlowType: sb.AuthFlowType.implicit,
      ),
    );
    final ts = DateTime.now().toUtc().millisecondsSinceEpoch;
    final email = 'srp.f043unit.$ts@gmail.com';
    final password = 'SrpAa1!${UuidV4Generator().nextId()}';

    final authRes = await client.auth.signUp(email: email, password: password);
    final userId = authRes.user?.id;
    expect(userId, isNotNull);
    expect(authRes.session, isNotNull);

    final owner = OwnerContext.authenticated(ownerId: userId!);
    final ownerProvider = _StaticOwnerProvider(owner);
    final idGen = UuidV4Generator();
    final gateway = SupabaseSyncGateway(client);

    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(() async {
      await db.close();
      client.dispose();
    });

    final pantryRepo = DriftPantryRepository(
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
      remoteGateway: gateway,
      readCursor: store.readCursor,
      applyPull: store.applyPull,
      onOperationRejected: store.reconcileRejectedOperation,
    );

    final flour = await pantryRepo.createIngredient(
      name: 'Bột mì $ts',
      defaultUnit: MeasurementUnit.gram,
    );
    final lot = await pantryRepo.addLot(
      ingredientId: flour.id,
      quantity: ExactQuantity.fromDecimal(1, MeasurementUnit.kilogram),
    );
    final cake = await recipeRepo.createRecipe(
      RecipeDraft(
        name: 'Bánh mì $ts',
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
      mealSlot: MealSlot.lunch,
      recipe: cake,
    );

    await engine.synchronize(owner);

    // 1. Cook 200 g from 1 kg lot -> 0.8 kg (800 millis in kg).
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

    final remoteAfterCook = await client
        .from('pantry_lots')
        .select('quantity_millis, unit')
        .eq('id', lot.id)
        .single();
    expect(remoteAfterCook['quantity_millis'], 800);
    expect(remoteAfterCook['unit'], 'kg');

    // 2. Change lot unit to 800 g before undo.
    await pantryRepo.updateLot(
      lotId: lot.id,
      quantity: ExactQuantity.fromDecimal(800, MeasurementUnit.gram),
    );
    final adjSnap = await engine.synchronize(owner);
    expect(adjSnap.runState, SyncRunState.idle);

    final remoteAfterAdjust = await client
        .from('pantry_lots')
        .select('quantity_millis, unit')
        .eq('id', lot.id)
        .single();
    expect(remoteAfterAdjust['quantity_millis'], 800000);
    expect(remoteAfterAdjust['unit'], 'g');

    // 3. Undo cooked -> restores 200 g -> 1000 g (1000000 millis in g).
    await mealRepo.undoCooked(meal.id);
    final undoSnap = await engine.synchronize(owner);
    expect(undoSnap.runState, SyncRunState.idle);

    final remoteAfterUndo = await client
        .from('pantry_lots')
        .select('quantity_millis, unit')
        .eq('id', lot.id)
        .single();
    expect(remoteAfterUndo['quantity_millis'], 1000000);
    expect(remoteAfterUndo['unit'], 'g');

    // Cleanup remote records.
    await client.from('stock_movements').delete().eq('owner_id', userId);
    await client.from('cooking_events').delete().eq('owner_id', userId);
    await client.from('meal_entries').delete().eq('owner_id', userId);
    await client.from('pantry_lots').delete().eq('owner_id', userId);
    await client.from('recipes').delete().eq('owner_id', userId);
    await client.from('ingredients').delete().eq('owner_id', userId);
    await client.from('processed_operations').delete().eq('owner_id', userId);
  }, skip: skipLiveTests);

  test('live F04.3 unit-aware cook_confirm (1 kg - 200 g), unit change before undo, and cook_undo', () async {
    final client = sb.SupabaseClient(
      SupabaseConfig.url,
      SupabaseConfig.anonKey,
      authOptions: const sb.AuthClientOptions(
        authFlowType: sb.AuthFlowType.implicit,
      ),
    );
    final ts = DateTime.now().toUtc().millisecondsSinceEpoch;
    final email = 'srp.f043unit.$ts@gmail.com';
    final password = 'SrpAa1!${UuidV4Generator().nextId()}';

    final authRes = await client.auth.signUp(email: email, password: password);
    final userId = authRes.user?.id;
    expect(userId, isNotNull);
    expect(authRes.session, isNotNull);

    final owner = OwnerContext.authenticated(ownerId: userId!);
    final ownerProvider = _StaticOwnerProvider(owner);
    final idGen = UuidV4Generator();
    final gateway = SupabaseSyncGateway(client);

    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(() async {
      await db.close();
      client.dispose();
    });

    final pantryRepo = DriftPantryRepository(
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
      remoteGateway: gateway,
      readCursor: store.readCursor,
      applyPull: store.applyPull,
      onOperationRejected: store.reconcileRejectedOperation,
    );

    final flour = await pantryRepo.createIngredient(
      name: 'Bột mì $ts',
      defaultUnit: MeasurementUnit.gram,
    );
    final lot = await pantryRepo.addLot(
      ingredientId: flour.id,
      quantity: ExactQuantity.fromDecimal(1, MeasurementUnit.kilogram),
    );
    final cake = await recipeRepo.createRecipe(
      RecipeDraft(
        name: 'Bánh mì $ts',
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
      mealSlot: MealSlot.lunch,
      recipe: cake,
    );

    await engine.synchronize(owner);

    // 1. Cook 200 g from 1 kg lot -> 0.8 kg (800 millis in kg).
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

    final remoteAfterCook = await client
        .from('pantry_lots')
        .select('quantity_millis, unit')
        .eq('id', lot.id)
        .single();
    expect(remoteAfterCook['quantity_millis'], 800);
    expect(remoteAfterCook['unit'], 'kg');

    // 2. Change lot unit to 800 g before undo.
    await pantryRepo.updateLot(
      lotId: lot.id,
      quantity: ExactQuantity.fromDecimal(800, MeasurementUnit.gram),
    );
    final adjSnap = await engine.synchronize(owner);
    expect(adjSnap.runState, SyncRunState.idle);

    final remoteAfterAdjust = await client
        .from('pantry_lots')
        .select('quantity_millis, unit')
        .eq('id', lot.id)
        .single();
    expect(remoteAfterAdjust['quantity_millis'], 800000);
    expect(remoteAfterAdjust['unit'], 'g');

    // 3. Undo cooked -> restores 200 g -> 1000 g (1000000 millis in g).
    await mealRepo.undoCooked(meal.id);
    final undoSnap = await engine.synchronize(owner);
    expect(undoSnap.runState, SyncRunState.idle);

    final remoteAfterUndo = await client
        .from('pantry_lots')
        .select('quantity_millis, unit')
        .eq('id', lot.id)
        .single();
    expect(remoteAfterUndo['quantity_millis'], 1000000);
    expect(remoteAfterUndo['unit'], 'g');

    // Cleanup remote records.
    await client.from('stock_movements').delete().eq('owner_id', userId);
    await client.from('cooking_events').delete().eq('owner_id', userId);
    await client.from('meal_entries').delete().eq('owner_id', userId);
    await client.from('pantry_lots').delete().eq('owner_id', userId);
    await client.from('recipes').delete().eq('owner_id', userId);
    await client.from('ingredients').delete().eq('owner_id', userId);
    await client.from('processed_operations').delete().eq('owner_id', userId);
  }, skip: skipLiveTests);
}
