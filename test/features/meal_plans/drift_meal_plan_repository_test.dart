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
import 'package:smart_recipe_planner/features/meal_plans/domain/meal_ingredient_checker.dart';
import 'package:smart_recipe_planner/features/pantry/data/drift_pantry_repository.dart';
import 'package:smart_recipe_planner/features/recipes/data/drift_recipe_repository.dart';
import 'package:smart_recipe_planner/features/recipes/domain/recipe.dart';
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
    if (owner == null) throw const OwnerRequiredFailure();
    return owner;
  }

  @override
  Stream<OwnerContext?> watchOwner() => Stream.value(_owner);

  void setOwner(OwnerContext? owner) => _owner = owner;
}

void main() {
  late Directory tempDir;
  late File dbFile;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('srp_meal_test_');
    dbFile = File(p.join(tempDir.path, 'meals.sqlite'));
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('LocalDate.startOfWeekMonday aligns any weekday to Monday', () {
    final thursday = LocalDate(2026, 12, 10); // Thursday
    final monday = thursday.startOfWeekMonday();
    expect(monday, LocalDate(2026, 12, 7));
    expect(monday.weekday, DateTime.monday);
    expect(LocalDate(2026, 12, 13).startOfWeekMonday(), monday); // Sunday
  });

  test(
    'persists weekly meal snapshot independently of later recipe edits/deletes',
    () async {
      final ownerA = OwnerContext.authenticated(ownerId: 'user-a');
      final ownerProvider = _MutableOwnerProvider(ownerA);
      final idGen = UuidV4Generator();

      final db1 = AppDatabase(NativeDatabase(dbFile));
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

      await pantry1.ensureStarterCatalog();
      final ingredients = await pantry1.listIngredients();
      final egg = ingredients.firstWhere((e) => e.name == 'Trứng gà');
      final tomato = ingredients.firstWhere((e) => e.name == 'Cà chua');

      final eggTomato = await recipe1.createRecipe(
        RecipeDraft(
          name: 'Trứng xào cà chua',
          baseServings: 2,
          ingredients: [
            RecipeIngredientDraft(
              ingredientId: egg.id,
              displayName: egg.name,
              quantity: ExactQuantity.fromDecimal(4, MeasurementUnit.fruit),
            ),
            RecipeIngredientDraft(
              ingredientId: tomato.id,
              displayName: tomato.name,
              quantity: ExactQuantity.fromDecimal(2, MeasurementUnit.fruit),
            ),
          ],
          steps: ['Đánh trứng và xào cà chua'],
        ),
      );
      final boiledEgg = await recipe1.createRecipe(
        RecipeDraft(
          name: 'Trứng luộc',
          baseServings: 1,
          ingredients: [
            RecipeIngredientDraft(
              ingredientId: egg.id,
              displayName: egg.name,
              quantity: ExactQuantity.fromDecimal(2, MeasurementUnit.fruit),
            ),
          ],
          steps: ['Luộc trứng 7 phút'],
        ),
      );

      final monday = LocalDate(2026, 12, 7);
      final entry1 = await meal1.addMealEntry(
        mealDate: monday,
        mealSlot: MealSlot.dinner,
        recipe: eggTomato,
        plannedServings: 4,
      );
      final entry2 = await meal1.addMealEntry(
        mealDate: monday,
        mealSlot: MealSlot.dinner,
        recipe: boiledEgg,
      );

      // Editing or deleting original recipe must NOT alter the scheduled snapshot.
      await recipe1.updateRecipe(
        eggTomato.id,
        RecipeDraft(
          name: 'Tên mới đã sửa',
          baseServings: 2,
          ingredients: [
            RecipeIngredientDraft(
              ingredientId: egg.id,
              displayName: egg.name,
              quantity: ExactQuantity.fromDecimal(1, MeasurementUnit.fruit),
            ),
          ],
          steps: ['Bước mới'],
        ),
      );
      await recipe1.deleteRecipe(boiledEgg.id);
      await db1.close();

      final db2 = AppDatabase(NativeDatabase(dbFile));
      final meal2 = DriftMealPlanRepository(
        database: db2,
        ownerContextProvider: ownerProvider,
        idGenerator: idGen,
      );
      final outbox2 = DriftOutboxRepository(
        database: db2,
        ownerContextProvider: ownerProvider,
        idGenerator: idGen,
      );

      final weekEntries = await meal2.listWeek(monday);
      expect(weekEntries, hasLength(2));
      final loaded1 = weekEntries.firstWhere((e) => e.id == entry1.id);
      final loaded2 = weekEntries.firstWhere((e) => e.id == entry2.id);

      expect(loaded1.snapshot.recipeName, 'Trứng xào cà chua');
      expect(loaded1.snapshot.ingredients, hasLength(2));
      expect(loaded1.plannedServings, 4);
      expect(loaded2.snapshot.recipeName, 'Trứng luộc');

      await meal2.updateServings(entry1.id, 3);
      expect((await meal2.findById(entry1.id))?.plannedServings, 3);

      await meal2.removeMealEntry(entry2.id);
      expect(await meal2.listWeek(monday), hasLength(1));

      final outbox = await outbox2.listAll();
      expect(
        outbox
            .where((e) => e.aggregateType == 'meal_entry')
            .map((e) => e.operationType),
        containsAll([
          OutboxOperationTypes.create,
          OutboxOperationTypes.update,
          OutboxOperationTypes.softDelete,
        ]),
      );

      await db2.close();
    },
  );

  test('confirms cooked atomically with FEFO lots, blocks double-tap, and rolls back on shortage', () async {
    final ownerA = OwnerContext.authenticated(ownerId: 'user-a');
    final ownerProvider = _MutableOwnerProvider(ownerA);
    final idGen = UuidV4Generator();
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

    final today = LocalDate(2026, 12, 10);
    final yesterday = LocalDate(2026, 12, 9);
    final tomorrow = LocalDate(2026, 12, 11);

    await pantry.ensureStarterCatalog();
    final ingredients = await pantry.listIngredients();
    final egg = ingredients.firstWhere((e) => e.name == 'Trứng gà');
    final pork = ingredients.firstWhere((e) => e.name == 'Thịt heo');

    final lotExpired = await pantry.addLot(
      ingredientId: egg.id,
      quantity: ExactQuantity.fromDecimal(5, MeasurementUnit.fruit),
      expiryDate: yesterday,
    );
    final lotToday = await pantry.addLot(
      ingredientId: egg.id,
      quantity: ExactQuantity.fromDecimal(2, MeasurementUnit.fruit),
      expiryDate: today,
    );
    final lotTomorrow = await pantry.addLot(
      ingredientId: egg.id,
      quantity: ExactQuantity.fromDecimal(3, MeasurementUnit.fruit),
      expiryDate: tomorrow,
    );
    final lotUnknown = await pantry.addLot(
      ingredientId: egg.id,
      quantity: ExactQuantity.fromDecimal(4, MeasurementUnit.fruit),
      expiryDate: null,
    );
    final lotPork = await pantry.addLot(
      ingredientId: pork.id,
      quantity: ExactQuantity.fromDecimal(1, MeasurementUnit.kilogram),
      expiryDate: tomorrow,
    );

    final dish1 = await recipeRepo.createRecipe(
      RecipeDraft(
        name: 'Trứng thịt',
        baseServings: 2,
        ingredients: [
          RecipeIngredientDraft(
            ingredientId: egg.id,
            displayName: egg.name,
            quantity: ExactQuantity.fromDecimal(6, MeasurementUnit.fruit),
          ),
          RecipeIngredientDraft(
            ingredientId: pork.id,
            displayName: pork.name,
            quantity: ExactQuantity.fromDecimal(500, MeasurementUnit.gram),
          ),
        ],
        steps: ['Nấu chung'],
      ),
    );
    final dish2 = await recipeRepo.createRecipe(
      RecipeDraft(
        name: 'Trứng thêm',
        baseServings: 1,
        ingredients: [
          RecipeIngredientDraft(
            ingredientId: egg.id,
            displayName: egg.name,
            quantity: ExactQuantity.fromDecimal(2, MeasurementUnit.fruit),
          ),
        ],
        steps: ['Luộc'],
      ),
    );

    final entry1 = await mealRepo.addMealEntry(
      mealDate: today,
      mealSlot: MealSlot.dinner,
      recipe: dish1,
    );
    await mealRepo.addMealEntry(
      mealDate: today,
      mealSlot: MealSlot.dinner,
      recipe: dish2,
    );

    // Rollback check: insufficient pork must NOT deduct eggs.
    await expectLater(
      mealRepo.confirmCooked(
        entryId: entry1.id,
        today: today,
        actualUsages: [
          ActualIngredientUsage(
            ingredientId: egg.id,
            displayName: egg.name,
            quantity: ExactQuantity.fromDecimal(6, MeasurementUnit.fruit),
          ),
          ActualIngredientUsage(
            ingredientId: pork.id,
            displayName: pork.name,
            quantity: ExactQuantity.fromDecimal(9999, MeasurementUnit.gram),
          ),
        ],
      ),
      throwsA(isA<ConflictFailure>()),
    );
    expect(
      (await pantry.listLots(ingredientId: egg.id))
          .firstWhere((l) => l.id == lotToday.id)
          .quantityMillis,
      2000,
    );

    final event = await mealRepo.confirmCooked(
      entryId: entry1.id,
      today: today,
      actualUsages: [
        ActualIngredientUsage(
          ingredientId: egg.id,
          displayName: egg.name,
          quantity: ExactQuantity.fromDecimal(6, MeasurementUnit.fruit),
        ),
        ActualIngredientUsage(
          ingredientId: pork.id,
          displayName: pork.name,
          quantity: ExactQuantity.fromDecimal(500, MeasurementUnit.gram),
        ),
      ],
    );
    expect(event.status, CookingEventStatus.confirmed);

    final eggLotsAfter = await pantry.listLots(ingredientId: egg.id);
    expect(
      eggLotsAfter.firstWhere((l) => l.id == lotExpired.id).quantityMillis,
      5000,
    );
    expect(
      eggLotsAfter.firstWhere((l) => l.id == lotToday.id).quantityMillis,
      0,
    );
    expect(
      eggLotsAfter.firstWhere((l) => l.id == lotToday.id).hasHistory,
      isTrue,
    );
    expect(
      eggLotsAfter.firstWhere((l) => l.id == lotTomorrow.id).quantityMillis,
      0,
    );
    expect(
      eggLotsAfter.firstWhere((l) => l.id == lotUnknown.id).quantityMillis,
      3000,
    );

    final porkLotAfter = (await pantry.listLots(ingredientId: pork.id))
        .firstWhere((l) => l.id == lotPork.id);
    expect(porkLotAfter.quantityMillis, 500);

    // Double-tap & cooked-entry guard.
    await expectLater(
      mealRepo.confirmCooked(
        entryId: entry1.id,
        today: today,
        actualUsages: const [],
      ),
      throwsA(isA<ConflictFailure>()),
    );
    await expectLater(
      mealRepo.updateServings(entry1.id, 5),
      throwsA(isA<ConflictFailure>()),
    );
    await expectLater(
      mealRepo.removeMealEntry(entry1.id),
      throwsA(isA<ConflictFailure>()),
    );

    // Partial cooked meal check: only dish2 (2 eggs) checked against 3 remaining eggs.
    final mealEntries = await mealRepo.listWeek(today.startOfWeekMonday());
    final check = const MealIngredientChecker().checkMeal(
      mealEntries: mealEntries
          .where((e) => e.mealDate == today && e.mealSlot == MealSlot.dinner)
          .toList(),
      pantryLots: await pantry.listLots(),
      today: today,
    );
    expect(check.cookedEntries, hasLength(1));
    expect(check.overallStatus, MealCheckOverallStatus.sufficient);
    expect(check.items.single.requiredQuantity.millis, 2000);
    expect(check.items.single.availableQuantity.millis, 3000);

    final outbox = await outboxRepo.listAll();
    expect(
      outbox.any(
        (e) =>
            e.operationId == event.id &&
            e.operationType == OutboxOperationTypes.cookConfirm,
      ),
      isTrue,
    );

    await db.close();
  });

  test('confirms cooked atomically with FEFO lots, blocks double-tap, and rolls back on shortage', () async {
    final ownerA = OwnerContext.authenticated(ownerId: 'user-a');
    final ownerProvider = _MutableOwnerProvider(ownerA);
    final idGen = UuidV4Generator();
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

    final today = LocalDate(2026, 12, 10);
    final yesterday = LocalDate(2026, 12, 9);
    final tomorrow = LocalDate(2026, 12, 11);

    await pantry.ensureStarterCatalog();
    final ingredients = await pantry.listIngredients();
    final egg = ingredients.firstWhere((e) => e.name == 'Trứng gà');
    final pork = ingredients.firstWhere((e) => e.name == 'Thịt heo');

    final lotExpired = await pantry.addLot(
      ingredientId: egg.id,
      quantity: ExactQuantity.fromDecimal(5, MeasurementUnit.fruit),
      expiryDate: yesterday,
    );
    final lotToday = await pantry.addLot(
      ingredientId: egg.id,
      quantity: ExactQuantity.fromDecimal(2, MeasurementUnit.fruit),
      expiryDate: today,
    );
    final lotTomorrow = await pantry.addLot(
      ingredientId: egg.id,
      quantity: ExactQuantity.fromDecimal(3, MeasurementUnit.fruit),
      expiryDate: tomorrow,
    );
    final lotUnknown = await pantry.addLot(
      ingredientId: egg.id,
      quantity: ExactQuantity.fromDecimal(4, MeasurementUnit.fruit),
      expiryDate: null,
    );
    final lotPork = await pantry.addLot(
      ingredientId: pork.id,
      quantity: ExactQuantity.fromDecimal(1, MeasurementUnit.kilogram),
      expiryDate: tomorrow,
    );

    final dish1 = await recipeRepo.createRecipe(
      RecipeDraft(
        name: 'Trứng thịt',
        baseServings: 2,
        ingredients: [
          RecipeIngredientDraft(
            ingredientId: egg.id,
            displayName: egg.name,
            quantity: ExactQuantity.fromDecimal(6, MeasurementUnit.fruit),
          ),
          RecipeIngredientDraft(
            ingredientId: pork.id,
            displayName: pork.name,
            quantity: ExactQuantity.fromDecimal(500, MeasurementUnit.gram),
          ),
        ],
        steps: ['Nấu chung'],
      ),
    );
    final dish2 = await recipeRepo.createRecipe(
      RecipeDraft(
        name: 'Trứng thêm',
        baseServings: 1,
        ingredients: [
          RecipeIngredientDraft(
            ingredientId: egg.id,
            displayName: egg.name,
            quantity: ExactQuantity.fromDecimal(2, MeasurementUnit.fruit),
          ),
        ],
        steps: ['Luộc'],
      ),
    );

    final entry1 = await mealRepo.addMealEntry(
      mealDate: today,
      mealSlot: MealSlot.dinner,
      recipe: dish1,
    );
    await mealRepo.addMealEntry(
      mealDate: today,
      mealSlot: MealSlot.dinner,
      recipe: dish2,
    );

    // Rollback check: insufficient pork must NOT deduct eggs.
    await expectLater(
      mealRepo.confirmCooked(
        entryId: entry1.id,
        today: today,
        actualUsages: [
          ActualIngredientUsage(
            ingredientId: egg.id,
            displayName: egg.name,
            quantity: ExactQuantity.fromDecimal(6, MeasurementUnit.fruit),
          ),
          ActualIngredientUsage(
            ingredientId: pork.id,
            displayName: pork.name,
            quantity: ExactQuantity.fromDecimal(9999, MeasurementUnit.gram),
          ),
        ],
      ),
      throwsA(isA<ConflictFailure>()),
    );
    expect(
      (await pantry.listLots(ingredientId: egg.id))
          .firstWhere((l) => l.id == lotToday.id)
          .quantityMillis,
      2000,
    );

    final event = await mealRepo.confirmCooked(
      entryId: entry1.id,
      today: today,
      actualUsages: [
        ActualIngredientUsage(
          ingredientId: egg.id,
          displayName: egg.name,
          quantity: ExactQuantity.fromDecimal(6, MeasurementUnit.fruit),
        ),
        ActualIngredientUsage(
          ingredientId: pork.id,
          displayName: pork.name,
          quantity: ExactQuantity.fromDecimal(500, MeasurementUnit.gram),
        ),
      ],
    );
    expect(event.status, CookingEventStatus.confirmed);

    final eggLotsAfter = await pantry.listLots(ingredientId: egg.id);
    expect(
      eggLotsAfter.firstWhere((l) => l.id == lotExpired.id).quantityMillis,
      5000,
    );
    expect(
      eggLotsAfter.firstWhere((l) => l.id == lotToday.id).quantityMillis,
      0,
    );
    expect(
      eggLotsAfter.firstWhere((l) => l.id == lotToday.id).hasHistory,
      isTrue,
    );
    expect(
      eggLotsAfter.firstWhere((l) => l.id == lotTomorrow.id).quantityMillis,
      0,
    );
    expect(
      eggLotsAfter.firstWhere((l) => l.id == lotUnknown.id).quantityMillis,
      3000,
    );

    final porkLotAfter = (await pantry.listLots(ingredientId: pork.id))
        .firstWhere((l) => l.id == lotPork.id);
    expect(porkLotAfter.quantityMillis, 500);

    // Double-tap & cooked-entry guard.
    await expectLater(
      mealRepo.confirmCooked(
        entryId: entry1.id,
        today: today,
        actualUsages: const [],
      ),
      throwsA(isA<ConflictFailure>()),
    );
    await expectLater(
      mealRepo.updateServings(entry1.id, 5),
      throwsA(isA<ConflictFailure>()),
    );
    await expectLater(
      mealRepo.removeMealEntry(entry1.id),
      throwsA(isA<ConflictFailure>()),
    );

    // Partial cooked meal check: only dish2 (2 eggs) checked against 3 remaining eggs.
    final mealEntries = await mealRepo.listWeek(today.startOfWeekMonday());
    final check = const MealIngredientChecker().checkMeal(
      mealEntries: mealEntries
          .where((e) => e.mealDate == today && e.mealSlot == MealSlot.dinner)
          .toList(),
      pantryLots: await pantry.listLots(),
      today: today,
    );
    expect(check.cookedEntries, hasLength(1));
    expect(check.overallStatus, MealCheckOverallStatus.sufficient);
    expect(check.items.single.requiredQuantity.millis, 2000);
    expect(check.items.single.availableQuantity.millis, 3000);

    final outbox = await outboxRepo.listAll();
    expect(
      outbox.any(
        (e) =>
            e.operationId == event.id &&
            e.operationType == OutboxOperationTypes.cookConfirm,
      ),
      isTrue,
    );

    // F03.4: Undo restores exact lots, preserves history, blocks double-undo,
    // and keeps expired lots marked expired when day advances.
    await pantry.updateLot(
      lotId: lotPork.id,
      quantity: ExactQuantity.fromDecimal(500, MeasurementUnit.gram),
      expiryDate: tomorrow,
    );
    final undoneEvent = await mealRepo.undoCooked(entry1.id);
    expect(undoneEvent.status, CookingEventStatus.undone);

    final eggLotsRestored = await pantry.listLots(ingredientId: egg.id);
    expect(
      eggLotsRestored.firstWhere((l) => l.id == lotToday.id).quantityMillis,
      2000,
    );
    expect(
      eggLotsRestored.firstWhere((l) => l.id == lotTomorrow.id).quantityMillis,
      3000,
    );
    expect(
      eggLotsRestored.firstWhere((l) => l.id == lotUnknown.id).quantityMillis,
      4000,
    );
    final porkRestored = (await pantry.listLots(ingredientId: pork.id)).single;
    expect(porkRestored.unit, MeasurementUnit.gram);
    expect(porkRestored.quantityMillis, 1000000);

    final movements = await db.select(db.stockMovements).get();
    expect(movements.where((m) => m.deltaMillis < 0), hasLength(4));
    expect(movements.where((m) => m.deltaMillis > 0), hasLength(4));
    final porkDeduction = movements.singleWhere(
      (m) => m.pantryLotId == lotPork.id && m.deltaMillis < 0,
    );
    final porkReversal = movements.singleWhere(
      (m) => m.reversedMovementId == porkDeduction.id,
    );
    expect(porkReversal.deltaMillis, 500);
    expect(porkReversal.unit, MeasurementUnit.kilogram.code);

    await expectLater(
      mealRepo.undoCooked(entry1.id),
      throwsA(isA<ConflictFailure>()),
    );

    final outboxAfterUndo = await outboxRepo.listAll();
    final undoOutbox = outboxAfterUndo.firstWhere(
      (e) => e.operationType == OutboxOperationTypes.cookUndo,
    );
    expect(undoOutbox.dependsOnOperationId, event.id);

    // If lotToday is expired on tomorrow, MealIngredientChecker excludes its 2 eggs.
    final checkNextDay = const MealIngredientChecker().checkMeal(
      mealEntries: [(await mealRepo.findById(entry1.id))!],
      pantryLots: await pantry.listLots(),
      today: tomorrow,
    );
    final eggCheckNextDay = checkNextDay.items.firstWhere(
      (i) => i.ingredientId == egg.id,
    );
    expect(eggCheckNextDay.availableQuantity.millis, 7000);

    await db.close();
  });
}
