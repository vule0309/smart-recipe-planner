import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:smart_recipe_planner/core/database/app_database.dart';
import 'package:smart_recipe_planner/core/errors/app_failure.dart';
import 'package:smart_recipe_planner/core/ownership/owner_context.dart';
import 'package:smart_recipe_planner/core/quantity/exact_quantity.dart';
import 'package:smart_recipe_planner/core/quantity/measurement_unit.dart';
import 'package:smart_recipe_planner/core/utils/id_generator.dart';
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
    tempDir = Directory.systemTemp.createTempSync('srp_recipe_test_');
    dbFile = File(p.join(tempDir.path, 'recipes.sqlite'));
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('creates, persists across reopen, updates, favorites, and deletes recipe with outbox', () async {
    final ownerA = OwnerContext.authenticated(ownerId: 'user-a');
    final ownerProvider = _MutableOwnerProvider(ownerA);
    final idGen = UuidV4Generator();

    final db1 = AppDatabase(NativeDatabase(dbFile));
    final pantry1 = DriftPantryRepository(
      database: db1,
      ownerContextProvider: ownerProvider,
      idGenerator: idGen,
    );
    final recipeRepo1 = DriftRecipeRepository(
      database: db1,
      ownerContextProvider: ownerProvider,
      idGenerator: idGen,
    );

    await pantry1.ensureStarterCatalog();
    final ingredients = await pantry1.listIngredients();
    final egg = ingredients.firstWhere((e) => e.name == 'Trứng gà');
    final tomato = ingredients.firstWhere((e) => e.name == 'Cà chua');

    final created = await recipeRepo1.createRecipe(
      RecipeDraft(
        name: 'Trứng xào cà chua',
        baseServings: 2,
        estimatedMinutes: 15,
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
          const RecipeIngredientDraft(
            displayName: 'Muối tiêu',
            isOptional: true,
            note: 'một ít',
          ),
        ],
        steps: ['Đánh tan trứng', 'Xào cà chua rồi đảo trứng chín'],
      ),
    );
    await db1.close();

    final db2 = AppDatabase(NativeDatabase(dbFile));
    final recipeRepo2 = DriftRecipeRepository(
      database: db2,
      ownerContextProvider: ownerProvider,
      idGenerator: idGen,
    );
    final outbox2 = DriftOutboxRepository(
      database: db2,
      ownerContextProvider: ownerProvider,
      idGenerator: idGen,
    );

    final loaded = await recipeRepo2.findById(created.id);
    expect(loaded, isNotNull);
    expect(loaded!.name, 'Trứng xào cà chua');
    expect(loaded.baseServings, 2);
    expect(loaded.estimatedMinutes, 15);
    expect(loaded.ingredients, hasLength(3));
    expect(loaded.steps, hasLength(2));
    expect(loaded.hasCompleteCalculationData, isTrue);

    await recipeRepo2.toggleFavorite(created.id, isFavorite: true);
    expect(
      await recipeRepo2.listRecipes(query: 'cà chua', favoritesOnly: true),
      hasLength(1),
    );

    await recipeRepo2.updateRecipe(
      created.id,
      RecipeDraft(
        name: 'Trứng chiên cà chua',
        baseServings: 3,
        estimatedMinutes: 20,
        isFavorite: true,
        ingredients: [
          RecipeIngredientDraft(
            ingredientId: egg.id,
            displayName: egg.name,
            quantity: ExactQuantity.fromDecimal(6, MeasurementUnit.fruit),
          ),
        ],
        steps: ['Chiên vàng đều'],
      ),
    );
    final updated = await recipeRepo2.findById(created.id);
    expect(updated!.name, 'Trứng chiên cà chua');
    expect(updated.ingredients, hasLength(1));
    expect(updated.steps, hasLength(1));

    await recipeRepo2.deleteRecipe(created.id);
    expect(await recipeRepo2.findById(created.id), isNull);

    final outbox = await outbox2.listAll();
    expect(
      outbox
          .where((e) => e.aggregateType == 'recipe')
          .map((e) => e.operationType),
      containsAll([
        OutboxOperationTypes.create,
        OutboxOperationTypes.update,
        OutboxOperationTypes.softDelete,
      ]),
    );

    await db2.close();
  });

  test(
    'validates servings, steps, unit compatibility, and isolates owners',
    () async {
      final ownerA = OwnerContext.authenticated(ownerId: 'user-a');
      final ownerB = OwnerContext.authenticated(ownerId: 'user-b');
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

      await pantry.ensureStarterCatalog();
      final egg = (await pantry.listIngredients()).firstWhere(
        (e) => e.name == 'Trứng gà',
      );

      await expectLater(
        recipeRepo.createRecipe(
          RecipeDraft(
            name: 'Món lỗi khẩu phần',
            baseServings: 0,
            ingredients: [
              RecipeIngredientDraft(
                ingredientId: egg.id,
                displayName: egg.name,
                quantity: ExactQuantity.fromDecimal(2, MeasurementUnit.fruit),
              ),
            ],
            steps: ['Nấu'],
          ),
        ),
        throwsA(isA<ValidationFailure>()),
      );

      await expectLater(
        recipeRepo.createRecipe(
          RecipeDraft(
            name: 'Món sai đơn vị',
            baseServings: 2,
            ingredients: [
              RecipeIngredientDraft(
                ingredientId: egg.id,
                displayName: egg.name,
                quantity: ExactQuantity.fromDecimal(100, MeasurementUnit.gram),
              ),
            ],
            steps: ['Nấu'],
          ),
        ),
        throwsA(isA<ValidationFailure>()),
      );

      final createdA = await recipeRepo.createRecipe(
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
          steps: ['Luộc 7 phút'],
        ),
      );

      ownerProvider.setOwner(ownerB);
      expect(await recipeRepo.listRecipes(), isEmpty);
      expect(await recipeRepo.findById(createdA.id), isNull);
      await expectLater(
        recipeRepo.deleteRecipe(createdA.id),
        throwsA(isA<NotFoundFailure>()),
      );

      await db.close();
    },
  );
}
