import 'package:flutter_test/flutter_test.dart';
import 'package:smart_recipe_planner/core/quantity/exact_quantity.dart';
import 'package:smart_recipe_planner/core/quantity/measurement_unit.dart';
import 'package:smart_recipe_planner/core/time/local_date.dart';
import 'package:smart_recipe_planner/features/meal_plans/domain/lot_allocator.dart';
import 'package:smart_recipe_planner/features/meal_plans/domain/meal_entry.dart';
import 'package:smart_recipe_planner/features/meal_plans/domain/meal_ingredient_checker.dart';
import 'package:smart_recipe_planner/features/pantry/domain/pantry_lot.dart';

void main() {
  const checker = MealIngredientChecker();
  final today = LocalDate(2026, 12, 10);
  final yesterday = LocalDate(2026, 12, 9);
  final nowUtc = DateTime.utc(2026, 12, 10);

  MealEntry makeEntry({
    required String id,
    required String name,
    required int baseServings,
    required int plannedServings,
    required List<MealIngredientSnapshot> ingredients,
    MealCookingStatus status = MealCookingStatus.planned,
  }) {
    return MealEntry(
      id: id,
      ownerId: 'u1',
      mealDate: today,
      mealSlot: MealSlot.dinner,
      plannedServings: plannedServings,
      snapshot: MealRecipeSnapshot(
        recipeName: name,
        baseServings: baseServings,
        ingredients: ingredients,
        steps: const [MealStepSnapshot(stepNumber: 1, instruction: 'Nấu')],
      ),
      cookingStatus: status,
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
    );
  }

  PantryLot makeLot({
    required String id,
    required String ingredientId,
    required int millis,
    required MeasurementUnit unit,
    LocalDate? expiryDate,
  }) {
    return PantryLot(
      id: id,
      ownerId: 'u1',
      ingredientId: ingredientId,
      quantityMillis: millis,
      unit: unit,
      expiryDate: expiryDate,
      hasHistory: false,
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
    );
  }

  test('aggregates duplicate ingredients across dishes, converts units, and excludes expired lots', () {
    final entries = [
      makeEntry(
        id: 'm1',
        name: 'Trứng xào',
        baseServings: 2,
        plannedServings: 4, // scales 2 eggs -> 4 eggs
        ingredients: const [
          MealIngredientSnapshot(
            ingredientId: 'egg',
            displayName: 'Trứng gà',
            quantityMillis: 2000,
            unit: MeasurementUnit.fruit,
            isOptional: false,
            sortOrder: 0,
          ),
          MealIngredientSnapshot(
            ingredientId: 'pork',
            displayName: 'Thịt heo',
            quantityMillis: 250000, // 250 g -> 500 g
            unit: MeasurementUnit.gram,
            isOptional: false,
            sortOrder: 1,
          ),
        ],
      ),
      makeEntry(
        id: 'm2',
        name: 'Thịt luộc',
        baseServings: 2,
        plannedServings: 2, // 0.5 kg = 500 g
        ingredients: const [
          MealIngredientSnapshot(
            ingredientId: 'pork',
            displayName: 'Thịt heo',
            quantityMillis: 500, // 0.5 kg
            unit: MeasurementUnit.kilogram,
            isOptional: false,
            sortOrder: 0,
          ),
          MealIngredientSnapshot(
            ingredientId: 'egg',
            displayName: 'Trứng gà',
            quantityMillis: 2000,
            unit: MeasurementUnit.fruit,
            isOptional: false,
            sortOrder: 1,
          ),
        ],
      ),
    ];

    final lots = [
      // Today's lot is usable (3 eggs)
      makeLot(
        id: 'l1',
        ingredientId: 'egg',
        millis: 3000,
        unit: MeasurementUnit.fruit,
        expiryDate: today,
      ),
      // Yesterday's lot is expired (10 eggs) -> must be excluded!
      makeLot(
        id: 'l2',
        ingredientId: 'egg',
        millis: 10000,
        unit: MeasurementUnit.fruit,
        expiryDate: yesterday,
      ),
      // Unknown expiry lot is usable (1 kg pork = 1000 g)
      makeLot(
        id: 'l3',
        ingredientId: 'pork',
        millis: 1000,
        unit: MeasurementUnit.kilogram,
        expiryDate: null,
      ),
    ];

    final summary = checker.checkMeal(
      mealEntries: entries,
      pantryLots: lots,
      today: today,
    );

    expect(summary.overallStatus, MealCheckOverallStatus.missing);
    final eggItem = summary.items.firstWhere((i) => i.ingredientId == 'egg');
    expect(eggItem.requiredQuantity.millis, 6000); // 4 + 2 = 6
    expect(eggItem.availableQuantity.millis, 3000);
    expect(eggItem.missingQuantity.millis, 3000);
    expect(eggItem.status, MealIngredientCheckStatus.missing);

    final porkItem = summary.items.firstWhere((i) => i.ingredientId == 'pork');
    expect(porkItem.requiredQuantity.millis, 1000000); // 500 g + 500 g = 1000 g
    expect(porkItem.availableQuantity.millis, 1000000);
    expect(porkItem.status, MealIngredientCheckStatus.sufficient);
  });

  test(
    'checks and allocates fractional quantities across grams and kilograms',
    () {
      final entry = makeEntry(
        id: 'm1',
        name: 'Món thịt',
        baseServings: 1,
        plannedServings: 1,
        ingredients: const [
          MealIngredientSnapshot(
            ingredientId: 'pork',
            displayName: 'Thịt heo',
            quantityMillis: 1,
            unit: MeasurementUnit.kilogram,
            isOptional: false,
            sortOrder: 0,
          ),
          MealIngredientSnapshot(
            ingredientId: 'pork',
            displayName: 'Thịt heo',
            quantityMillis: 500,
            unit: MeasurementUnit.gram,
            isOptional: false,
            sortOrder: 1,
          ),
        ],
      );
      final lots = [
        makeLot(
          id: 'earliest',
          ingredientId: 'pork',
          millis: 500,
          unit: MeasurementUnit.gram,
          expiryDate: today,
        ),
        makeLot(
          id: 'later',
          ingredientId: 'pork',
          millis: 1000,
          unit: MeasurementUnit.kilogram,
        ),
      ];

      final summary = checker.checkMeal(
        mealEntries: [entry],
        pantryLots: lots,
        today: today,
      );
      final item = summary.items.single;
      expect(item.requiredQuantity.unit, MeasurementUnit.gram);
      expect(item.requiredQuantity.millis, 1500);
      expect(item.availableQuantity.millis, 1000500);

      final allocations = const LotAllocator().allocate(
        ingredientId: 'pork',
        displayName: 'Thịt heo',
        requiredQuantity: ExactQuantity.fromMillis(1, MeasurementUnit.kilogram),
        allLots: lots,
        today: today,
      );
      expect(allocations.map((a) => a.lot.id), ['earliest', 'later']);
      expect(allocations.last.deducted.unit, MeasurementUnit.gram);
      expect(allocations.last.deducted.millis, 500);
      expect(allocations.last.remaining.unit, MeasurementUnit.gram);
      expect(allocations.last.remaining.millis, 999500);
    },
  );

  test('ignores already cooked entries in pending check and flags unquantified required items', () {
    final entries = [
      makeEntry(
        id: 'm1',
        name: 'Món đã nấu',
        baseServings: 1,
        plannedServings: 1,
        status: MealCookingStatus.cooked,
        ingredients: const [
          MealIngredientSnapshot(
            ingredientId: 'egg',
            displayName: 'Trứng gà',
            quantityMillis: 10000,
            unit: MeasurementUnit.fruit,
            isOptional: false,
            sortOrder: 0,
          ),
        ],
      ),
      makeEntry(
        id: 'm2',
        name: 'Món chưa nấu',
        baseServings: 1,
        plannedServings: 1,
        ingredients: const [
          MealIngredientSnapshot(
            ingredientId: null,
            displayName: 'Nước dùng',
            quantityMillis: null,
            unit: null,
            isOptional: false,
            sortOrder: 0,
          ),
          MealIngredientSnapshot(
            ingredientId: null,
            displayName: 'Tiêu xay',
            quantityMillis: null,
            unit: null,
            isOptional: true,
            note: 'một ít',
            sortOrder: 1,
          ),
        ],
      ),
    ];

    final summary = checker.checkMeal(
      mealEntries: entries,
      pantryLots: const [],
      today: today,
    );

    expect(summary.cookedEntries, hasLength(1));
    expect(summary.items, isEmpty); // cooked entry's 10 eggs not counted!
    expect(summary.uncheckableItems, hasLength(1));
    expect(summary.optionalItems, hasLength(1));
    expect(summary.overallStatus, MealCheckOverallStatus.incompleteData);
  });
}
