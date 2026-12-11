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
import 'package:smart_recipe_planner/features/meal_plans/domain/meal_entry.dart';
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
  testWidgets('schedules dish into meal slot and opens scaled snapshot detail', (
    WidgetTester tester,
  ) async {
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

    // Go back and open Kiểm tra nguyên liệu (only 1 button per non-empty slot).
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Kiểm tra nguyên liệu'), findsOneWidget);
    await tester.tap(find.text('Kiểm tra nguyên liệu'));
    await tester.pumpAndSettle();
    expect(find.text('Thiếu nguyên liệu so với kho hiện tại'), findsOneWidget);
    expect(find.text('Thiếu 4 quả'), findsOneWidget);

    // Go back, seed 4 eggs into pantry, then confirm cooked and undo cooked!
    await tester.pageBack();
    await tester.pumpAndSettle();
    await pantryRepo.addLot(
      ingredientId: egg.id,
      quantity: ExactQuantity.fromDecimal(4, MeasurementUnit.fruit),
    );
    await tester.tap(find.text('Nấu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Xác nhận đã nấu'));
    await tester.pumpAndSettle();

    expect(find.text('Đã nấu'), findsOneWidget);
    expect(find.text('Hoàn tác'), findsOneWidget);
    expect(
      (await pantryRepo.listLots(ingredientId: egg.id)).single.quantityMillis,
      0,
    );

    await tester.tap(find.text('Hoàn tác'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hoàn tác').last);
    await tester.pumpAndSettle();

    expect(find.text('Nấu'), findsOneWidget);
    expect(find.text('Đã nấu'), findsNothing);
    expect(
      (await pantryRepo.listLots(ingredientId: egg.id)).single.quantityMillis,
      4000,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
    await tester.runAsync(db.close);
  });

  testWidgets(
    'displays current month/year, toggles month view, and navigates weeks/months',
    (WidgetTester tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      final owner = OwnerContext.authenticated(ownerId: 'test-user');
      final today = LocalDate.today();
      final prevMonth = today.firstDayOfMonth.addMonths(-1);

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

      // Shows full month/year header and today's full date banner.
      expect(find.text('Tháng ${today.month}, ${today.year}'), findsOneWidget);
      final dayStr = today.day.toString().padLeft(2, '0');
      final monthStr = today.month.toString().padLeft(2, '0');
      expect(
        find.textContaining('$dayStr/$monthStr/${today.year}'),
        findsOneWidget,
      );

      // Navigate week forward and back to today.
      final nextWeekDate = today.addDays(7);
      await tester.tap(find.byTooltip('Tuần sau'));
      await tester.pumpAndSettle();
      expect(
        find.text('Tháng ${nextWeekDate.month}, ${nextWeekDate.year}'),
        findsOneWidget,
      );

      await tester.tap(find.text('Hôm nay').first);
      await tester.pumpAndSettle();
      expect(find.text('Tháng ${today.month}, ${today.year}'), findsOneWidget);

      // Expand month view and browse previous month.
      await tester.tap(find.byTooltip('Mở lịch tháng'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Tháng trước'), findsOneWidget);

      await tester.tap(find.byTooltip('Tháng trước'));
      await tester.pumpAndSettle();
      expect(
        find.text('Tháng ${prevMonth.month}, ${prevMonth.year}'),
        findsOneWidget,
      );

      // Tap day 15 in the displayed previous month and verify date banner updates.
      await tester.tap(find.text('15').first);
      await tester.pumpAndSettle();
      final prevMonthStr = prevMonth.month.toString().padLeft(2, '0');
      expect(
        find.textContaining('15/$prevMonthStr/${prevMonth.year}'),
        findsOneWidget,
      );

      // Collapse back to week strip and verify LocalDate.addMonths clamping.
      await tester.tap(find.byTooltip('Thu gọn lịch tuần'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Tuần trước'), findsOneWidget);
      expect(LocalDate(2026, 1, 31).addMonths(1), LocalDate(2026, 2, 28));
      expect(LocalDate(2024, 1, 31).addMonths(1), LocalDate(2024, 2, 29));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
      await tester.runAsync(db.close);
    },
  );

  testWidgets(
    'edits servings without dispose crash and renders long units without overflow',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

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
      final mealPlanRepo = DriftMealPlanRepository(
        database: db,
        ownerContextProvider: staticOwner,
        idGenerator: idGen,
      );

      await pantryRepo.ensureStarterCatalog();
      final seasoning = await pantryRepo.createIngredient(
        name: 'Hạt nêm',
        defaultUnit: MeasurementUnit.teaspoon,
      );
      final recipe = await recipeRepo.createRecipe(
        RecipeDraft(
          name: 'Thịt gà xào cà chua nhanh gọn',
          baseServings: 2,
          ingredients: [
            RecipeIngredientDraft(
              ingredientId: seasoning.id,
              displayName: seasoning.name,
              quantity: ExactQuantity.fromDecimal(1, MeasurementUnit.teaspoon),
            ),
          ],
          steps: ['Xào nhanh trên lửa lớn'],
        ),
      );
      await mealPlanRepo.addMealEntry(
        mealDate: LocalDate.today(),
        mealSlot: MealSlot.lunch,
        recipe: recipe,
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

      // Cancel and save edit-servings dialog without _dependents.isEmpty error.
      await tester.tap(find.byTooltip('Tùy chọn món'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Chỉnh khẩu phần'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hủy'));
      await tester.pumpAndSettle();
      expect(find.text('2 khẩu phần'), findsOneWidget);

      await tester.tap(find.byTooltip('Tùy chọn món'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Chỉnh khẩu phần'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '5');
      await tester.tap(find.text('Lưu'));
      await tester.pumpAndSettle();
      expect(find.text('5 khẩu phần'), findsOneWidget);

      // Open ConfirmCookedSheet with "muỗng cà phê" on 390x844 without overflow.
      await tester.tap(find.text('Nấu'));
      await tester.pumpAndSettle();
      expect(find.text('muỗng cà phê'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
      await tester.runAsync(db.close);
    },
  );
}
