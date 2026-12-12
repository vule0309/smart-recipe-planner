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
import 'package:smart_recipe_planner/features/pantry/data/drift_pantry_repository.dart';
import 'package:smart_recipe_planner/features/recipes/data/drift_recipe_repository.dart';
import 'package:smart_recipe_planner/features/recipes/domain/recipe.dart';
import 'package:smart_recipe_planner/features/recipes/presentation/recipes_page.dart';
import 'package:smart_recipe_planner/features/sync/data/drift_outbox_repository.dart';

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
  testWidgets('creates, views, edits, and deletes recipe with outbox', (
    WidgetTester tester,
  ) async {
    final db = AppDatabase(NativeDatabase.memory());
    final owner = OwnerContext.authenticated(ownerId: 'test-user');

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          ownerContextProvider.overrideWith(() => _TestOwnerNotifier(owner)),
        ],
        child: const MaterialApp(home: RecipesPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Sổ tay món ăn đang trống'), findsOneWidget);

    await tester.tap(find.text('Thêm món'));
    await tester.pumpAndSettle();

    // Fill recipe name (0), servings (1, default 2), minutes (2), qty (3), step (4).
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Canh cà chua');
    await tester.enterText(fields.at(3), '3');
    await tester.enterText(fields.at(4), 'Đun sôi nước và cho cà chua vào');

    await tester.tap(find.text('Lưu món ăn'));
    await tester.pumpAndSettle();

    expect(find.text('Canh cà chua'), findsOneWidget);

    // Open detail page.
    await tester.tap(find.text('Canh cà chua'));
    await tester.pumpAndSettle();
    expect(find.text('Nguyên liệu'), findsOneWidget);
    expect(find.text('Cách nấu'), findsOneWidget);
    expect(find.text('Đun sôi nước và cho cà chua vào'), findsOneWidget);

    // Edit recipe name.
    await tester.tap(find.byTooltip('Chỉnh sửa'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).at(0),
      'Canh cà chua trứng',
    );
    await tester.tap(find.text('Lưu thay đổi'));
    await tester.pumpAndSettle();
    expect(find.text('Canh cà chua trứng'), findsOneWidget);

    // Delete recipe.
    await tester.tap(find.byTooltip('Xóa món'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Xóa'));
    await tester.pumpAndSettle();
    expect(find.text('Sổ tay món ăn đang trống'), findsOneWidget);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    );
    final outbox = await container.read(outboxRepositoryProvider).listAll();
    expect(outbox.length, 3);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
    await tester.runAsync(db.close);
  });

  testWidgets('searches by recipe name or ingredient and filters favorites', (
    WidgetTester tester,
  ) async {
    final db = AppDatabase(NativeDatabase.memory());
    final owner = OwnerContext.authenticated(ownerId: 'test-user');
    final idGen = UuidV4Generator();
    final staticOwner = _StaticOwnerProvider(owner);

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
    final ingredients = await pantryRepo.listIngredients();
    final egg = ingredients.firstWhere((e) => e.name == 'Trứng gà');
    final pork = ingredients.firstWhere((e) => e.name == 'Thịt heo');

    await recipeRepo.createRecipe(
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
        steps: ['Đánh trứng và chiên'],
      ),
    );
    await recipeRepo.createRecipe(
      RecipeDraft(
        name: 'Thịt kho',
        baseServings: 3,
        isFavorite: true,
        source: RecipeSource.ai,
        ingredients: [
          RecipeIngredientDraft(
            ingredientId: pork.id,
            displayName: pork.name,
            quantity: ExactQuantity.fromDecimal(300, MeasurementUnit.gram),
          ),
        ],
        steps: ['Kho thịt với nước mắm'],
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          ownerContextProvider.overrideWith(() => _TestOwnerNotifier(owner)),
        ],
        child: const MaterialApp(home: RecipesPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Trứng chiên'), findsOneWidget);
    expect(find.text('Thịt kho'), findsOneWidget);
    expect(find.text('Yêu thích (1)'), findsOneWidget);
    expect(find.text('Tất cả (2)'), findsOneWidget);
    expect(find.text('Gợi ý AI (1)'), findsOneWidget);
    expect(find.text('Tự thêm (1)'), findsOneWidget);

    // Search by recipe name.
    await tester.enterText(find.byType(TextField), 'Trứng');
    await tester.pumpAndSettle();
    expect(find.text('Trứng chiên'), findsOneWidget);
    expect(find.text('Thịt kho'), findsNothing);

    // Search by ingredient name.
    await tester.enterText(find.byType(TextField), 'Thịt heo');
    await tester.pumpAndSettle();
    expect(find.text('Thịt kho'), findsOneWidget);
    expect(find.text('Trứng chiên'), findsNothing);

    // Clear search and filter by favorites.
    await tester.tap(find.byTooltip('Xóa từ khóa'));
    await tester.pumpAndSettle();
    expect(find.text('Trứng chiên'), findsOneWidget);

    await tester.tap(find.text('Yêu thích (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Thịt kho'), findsOneWidget);
    expect(find.text('Trứng chiên'), findsNothing);

    // Clear favorite filter and filter by source chip.
    await tester.tap(find.text('Yêu thích (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tự thêm (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Trứng chiên'), findsOneWidget);
    expect(find.text('Thịt kho'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
    await tester.runAsync(db.close);
  });
}
