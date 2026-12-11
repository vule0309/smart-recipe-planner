import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_recipe_planner/core/database/app_database.dart';
import 'package:smart_recipe_planner/core/database/database_provider.dart';
import 'package:smart_recipe_planner/core/ownership/owner_context.dart';
import 'package:smart_recipe_planner/core/ownership/owner_context_notifier.dart';
import 'package:smart_recipe_planner/core/quantity/exact_quantity.dart';
import 'package:smart_recipe_planner/core/quantity/measurement_unit.dart';
import 'package:smart_recipe_planner/core/time/local_date.dart';
import 'package:smart_recipe_planner/core/utils/id_generator.dart';
import 'package:smart_recipe_planner/features/meal_plans/data/drift_meal_plan_repository.dart';
import 'package:smart_recipe_planner/features/meal_plans/domain/cooking_event.dart';
import 'package:smart_recipe_planner/features/meal_plans/domain/meal_entry.dart';
import 'package:smart_recipe_planner/features/meal_plans/presentation/meal_plan_page.dart';
import 'package:smart_recipe_planner/features/pantry/data/drift_pantry_repository.dart';
import 'package:smart_recipe_planner/features/recipes/data/drift_recipe_repository.dart';
import 'package:smart_recipe_planner/features/recipes/domain/recipe.dart';
import 'package:smart_recipe_planner/features/sync/data/drift_outbox_repository.dart';
import 'package:smart_recipe_planner/features/sync/data/drift_sync_store.dart';
import 'package:smart_recipe_planner/features/sync/domain/outbox_entry.dart';

class _TestOwnerNotifier extends OwnerContextNotifier {
  _TestOwnerNotifier(this._initialOwner);
  final OwnerContext? _initialOwner;

  @override
  OwnerContext? build() => _initialOwner;
}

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
  testWidgets(
    'MealPlanPage shows Cần xử lý đồng bộ and SyncResolutionSheet cancels rejected cooking',
    (WidgetTester tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      final owner = OwnerContext.authenticated(ownerId: 'ui-conflict-user');
      final staticOwner = _StaticOwnerProvider(owner);
      final idGen = UuidV4Generator();

      final pantryRepo = DriftPantryRepository(
        database: db,
        ownerContextProvider: staticOwner,
        idGenerator: idGen,
      );
      final recipeRepo = DriftRecipeRepository(
        database: db,
        ownerContextProvider: staticOwner,
        idGenerator: idGen,
      );
      final mealRepo = DriftMealPlanRepository(
        database: db,
        ownerContextProvider: staticOwner,
        idGenerator: idGen,
      );
      final outboxRepo = DriftOutboxRepository(
        database: db,
        ownerContextProvider: staticOwner,
        idGenerator: idGen,
      );
      final store = DriftSyncStore(db);

      await pantryRepo.ensureStarterCatalog();
      final egg = (await pantryRepo.listIngredients()).firstWhere(
        (e) => e.name == 'Trứng gà',
      );
      await pantryRepo.addLot(
        ingredientId: egg.id,
        quantity: ExactQuantity.fromDecimal(4, MeasurementUnit.fruit),
      );
      final recipe = await recipeRepo.createRecipe(
        RecipeDraft(
          name: 'Trứng chiên đối soát',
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
      final entry = await mealRepo.addMealEntry(
        mealDate: LocalDate.today(),
        mealSlot: MealSlot.lunch,
        recipe: recipe,
      );
      final event = await mealRepo.confirmCooked(
        entryId: entry.id,
        actualUsages: [
          ActualIngredientUsage(
            ingredientId: egg.id,
            displayName: egg.name,
            quantity: ExactQuantity.fromDecimal(3, MeasurementUnit.fruit),
          ),
        ],
      );
      await outboxRepo.markStatus(
        operationId: event.id,
        status: OutboxStatus.rejected,
        errorCode: 'insufficient_stock',
        errorMessage: 'Tồn kho trên máy chủ không đủ.',
      );
      final op = (await outboxRepo.findByOperationId(event.id))!;
      await store.reconcileRejectedOperation(ownerId: owner.ownerId, entry: op);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            ownerContextProvider.overrideWith(() => _TestOwnerNotifier(owner)),
          ],
          child: const MaterialApp(home: MealPlanPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Cần xử lý đồng bộ'), findsOneWidget);
      expect(find.text('Đã nấu'), findsNothing);

      await tester.tap(find.text('Cần xử lý đồng bộ'));
      await tester.pumpAndSettle();

      expect(find.text('Xử lý đồng bộ: Trứng chiên đối soát'), findsOneWidget);
      expect(find.text('Tồn kho trên máy chủ không đủ.'), findsOneWidget);

      await tester.tap(find.text('Hủy ghi nhận'));
      await tester.pumpAndSettle();

      expect(find.text('Cần xử lý đồng bộ'), findsNothing);
      expect(find.text('Nấu'), findsOneWidget);
      expect(find.text('Đã nấu'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await db.close();
    },
  );
}
