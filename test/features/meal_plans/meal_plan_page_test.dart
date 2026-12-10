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
import 'package:smart_recipe_planner/core/utils/id_generator.dart';
import 'package:smart_recipe_planner/features/meal_plans/presentation/meal_plan_page.dart';
import 'package:smart_recipe_planner/features/pantry/data/drift_pantry_repository.dart';
import 'package:smart_recipe_planner/features/recipes/data/drift_recipe_repository.dart';
import 'package:smart_recipe_planner/features/recipes/domain/recipe.dart';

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
    'schedules dish into meal slot and opens scaled snapshot detail',
    (WidgetTester tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      final owner = OwnerContext.authenticated(ownerId: 'test-user');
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

      await pantryRepo.ensureStarterCatalog();
      final egg = (await pantryRepo.listIngredients()).firstWhere(
        (e) => e.name == 'Trứng gà',
      );
      await recipeRepo.createRecipe(
        RecipeDraft(
          name: 'Trứng ốp la',
          baseServings: 2,
          ingredients: [
            RecipeIngredientDraft(
              ingredientId: egg.id,
              displayName: egg.name,
              quantity: ExactQuantity.fromDecimal(2, MeasurementUnit.fruit),
            ),
          ],
          steps: ['Chiên trứng trên chảo nóng'],
        ),
      );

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

      expect(find.text('Thực đơn tuần'), findsOneWidget);
      expect(find.text('Bữa Sáng'), findsOneWidget);
      expect(find.text('Bữa Trưa'), findsOneWidget);
      expect(find.text('Bữa Tối'), findsOneWidget);

      // Add dish to Bữa Trưa (index 1 of "Thêm món").
      await tester.tap(find.text('Thêm món').at(1));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).last, '4');
      await tester.tap(find.text('Xác nhận'));
      await tester.pumpAndSettle();

      expect(find.text('Trứng ốp la'), findsOneWidget);
      expect(find.text('4 khẩu phần'), findsOneWidget);

      // Open snapshot detail and verify scaled quantity (2 * 4 / 2 = 4 quả).
      await tester.tap(find.text('Trứng ốp la'));
      await tester.pumpAndSettle();
      expect(find.text('4 quả'), findsOneWidget);
      expect(find.text('Chiên trứng trên chảo nóng'), findsOneWidget);

      // Go back and open Kiểm tra nguyên liệu -> missing 4 quả since pantry is empty.
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kiểm tra nguyên liệu').first);
      await tester.pumpAndSettle();
      expect(
        find.text('Thiếu nguyên liệu so với kho hiện tại'),
        findsOneWidget,
      );
      expect(find.text('Thiếu 4 quả'), findsOneWidget);

      // Go back, seed 4 eggs into pantry, then confirm cooked and undo cooked!
      await tester.pageBack();
      await tester.pumpAndSettle();
      await pantryRepo.addLot(
        ingredientId: egg.id,
        quantity: ExactQuantity.fromDecimal(4, MeasurementUnit.fruit),
      );
      await tester.tap(find.text('Đã nấu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Xác nhận đã nấu'));
      await tester.pumpAndSettle();

      expect(find.text('Hoàn tác'), findsOneWidget);
      expect(
        (await pantryRepo.listLots(ingredientId: egg.id)).single.quantityMillis,
        0,
      );

      await tester.tap(find.text('Hoàn tác'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hoàn tác').last);
      await tester.pumpAndSettle();

      expect(find.text('Đã nấu'), findsOneWidget);
      expect(
        (await pantryRepo.listLots(ingredientId: egg.id)).single.quantityMillis,
        4000,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
      await tester.runAsync(db.close);
    },
  );
}
