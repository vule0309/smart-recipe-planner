import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_recipe_planner/core/database/app_database.dart';
import 'package:smart_recipe_planner/core/database/database_provider.dart';
import 'package:smart_recipe_planner/core/network/network_checker.dart';
import 'package:smart_recipe_planner/core/ownership/owner_context.dart';
import 'package:smart_recipe_planner/core/ownership/owner_context_notifier.dart';
import 'package:smart_recipe_planner/core/quantity/exact_quantity.dart';
import 'package:smart_recipe_planner/core/quantity/measurement_unit.dart';
import 'package:smart_recipe_planner/core/time/local_date.dart';
import 'package:smart_recipe_planner/core/utils/id_generator.dart';
import 'package:smart_recipe_planner/features/ai_suggestions/domain/ai_dish_pantry_reconciler.dart';
import 'package:smart_recipe_planner/features/ai_suggestions/domain/ai_gateway.dart';
import 'package:smart_recipe_planner/features/ai_suggestions/domain/ai_suggestion_contract.dart';
import 'package:smart_recipe_planner/features/ai_suggestions/presentation/ai_suggestions_controller.dart';
import 'package:smart_recipe_planner/features/pantry/data/drift_pantry_repository.dart';
import 'package:smart_recipe_planner/features/pantry/domain/ingredient.dart';
import 'package:smart_recipe_planner/features/pantry/domain/pantry_lot.dart';
import 'package:smart_recipe_planner/features/pantry/presentation/pantry_controller.dart';
import 'package:smart_recipe_planner/features/recipes/data/drift_recipe_repository.dart';
import 'package:smart_recipe_planner/features/recipes/domain/recipe.dart';

class _AlwaysOnlineChecker implements NetworkChecker {
  @override
  Future<bool> hasConnection() async => true;
}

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

class _SingleDishGateway implements AiSuggestionGateway {
  _SingleDishGateway(this.dish);
  final AiSuggestedDish dish;

  @override
  Stream<AiStreamEvent> streamSuggestion(AiSuggestionRequest request) async* {
    yield const AiStreamDeltaEvent(textChunk: '{"name":"test"}');
    yield AiStreamResultEvent(dish: dish);
    yield const AiStreamDoneEvent(model: 'gemini-test');
  }
}

void main() {
  const reconciler = AiDishPantryReconciler();
  final now = DateTime.utc(2026, 12, 11);
  final today = LocalDate(2026, 12, 11);

  test('maps ingredients deterministically, converts units, ignores expired lots, and computes partial/full missing', () {
    final catalog = [
      Ingredient(
        id: 'ing-carrot',
        ownerId: 'u1',
        name: 'Cà rốt',
        normalizedName: 'cà rốt',
        unitGroup: UnitGroup.mass,
        defaultUnit: MeasurementUnit.gram,
        isStarterCatalog: true,
        createdAtUtc: now,
        updatedAtUtc: now,
      ),
      Ingredient(
        id: 'ing-rice',
        ownerId: 'u1',
        name: 'Gạo',
        normalizedName: 'gạo',
        unitGroup: UnitGroup.mass,
        defaultUnit: MeasurementUnit.gram,
        isStarterCatalog: true,
        createdAtUtc: now,
        updatedAtUtc: now,
      ),
    ];

    final lots = [
      // 1 kg rice (usable)
      PantryLot(
        id: 'lot-rice',
        ownerId: 'u1',
        ingredientId: 'ing-rice',
        quantityMillis: 1 * ExactQuantity.scale,
        unit: MeasurementUnit.kilogram,
        hasHistory: false,
        createdAtUtc: now,
        updatedAtUtc: now,
      ),
      // 100 g carrot (usable) + 500 g carrot (expired yesterday)
      PantryLot(
        id: 'lot-carrot-ok',
        ownerId: 'u1',
        ingredientId: 'ing-carrot',
        quantityMillis: 100 * ExactQuantity.scale,
        unit: MeasurementUnit.gram,
        hasHistory: false,
        createdAtUtc: now,
        updatedAtUtc: now,
      ),
      PantryLot(
        id: 'lot-carrot-exp',
        ownerId: 'u1',
        ingredientId: 'ing-carrot',
        quantityMillis: 500 * ExactQuantity.scale,
        unit: MeasurementUnit.gram,
        hasHistory: false,
        expiryDate: LocalDate(2026, 12, 10),
        createdAtUtc: now,
        updatedAtUtc: now,
      ),
    ];

    final dish = AiSuggestedDish(
      name: 'Cơm chiên đậu phụ cà rốt',
      servings: 2,
      estimatedMinutes: 20,
      ingredients: [
        AiDishIngredient(
          name: 'Gao', // unaccented match
          quantityMillis: 300 * ExactQuantity.scale,
          unit: MeasurementUnit.gram,
          rawUnit: 'g',
        ),
        AiDishIngredient(
          name: 'Cà rốt',
          quantityMillis: 250 * ExactQuantity.scale,
          unit: MeasurementUnit.gram,
          rawUnit: 'g',
        ),
        AiDishIngredient(
          name: 'Đậu phụ',
          quantityMillis: 2 * ExactQuantity.scale,
          unit: MeasurementUnit.piece,
          rawUnit: 'miếng',
        ),
      ],
      // Even if AI claims nothing is missing, app logic recomputes accurately.
      missingIngredients: const [],
      steps: const ['Nấu cơm', 'Xào cà rốt và đậu phụ'],
    );

    final mapped = reconciler.mapDishIngredients(dish: dish, catalog: catalog);
    expect(mapped[0].matchedIngredient?.id, 'ing-rice');
    expect(mapped[1].matchedIngredient?.id, 'ing-carrot');
    expect(mapped[2].matchedIngredient, isNull);

    final result = reconciler.reconcile(
      ingredients: mapped,
      pantryLots: lots,
      today: today,
    );

    expect(result.canSave, isTrue);
    expect(result.availableItems, hasLength(1));
    expect(result.availableItems.single.displayName, 'Gạo');

    expect(result.missingItems, hasLength(2));
    final carrotMissing = result.missingItems.firstWhere(
      (m) => m.displayName == 'Cà rốt',
    );
    expect(carrotMissing.missingStatus, AiMissingStatus.partial);
    expect(carrotMissing.missingQuantity?.toDouble(), 150);

    final tofuMissing = result.missingItems.firstWhere(
      (m) => m.displayName == 'Đậu phụ',
    );
    expect(tofuMissing.missingStatus, AiMissingStatus.full);
    expect(tofuMissing.missingQuantity?.toDouble(), 2);
  });

  test('preserves fractional stock when the catalog unit is kilograms', () {
    final ingredient = Ingredient(
      id: 'ing-salt',
      ownerId: 'u1',
      name: 'Muối',
      normalizedName: 'muối',
      unitGroup: UnitGroup.mass,
      defaultUnit: MeasurementUnit.kilogram,
      isStarterCatalog: false,
      createdAtUtc: now,
      updatedAtUtc: now,
    );
    final result = reconciler.reconcile(
      ingredients: [
        AiEditableDishIngredient(
          name: ingredient.name,
          matchedIngredient: ingredient,
          quantity: ExactQuantity.fromMillis(900, MeasurementUnit.gram),
        ),
      ],
      pantryLots: [
        PantryLot(
          id: 'salt-lot',
          ownerId: ingredient.ownerId,
          ingredientId: ingredient.id,
          quantityMillis: 700,
          unit: MeasurementUnit.gram,
          hasHistory: false,
          createdAtUtc: now,
          updatedAtUtc: now,
        ),
      ],
      today: today,
    );

    expect(result.availableItems, isEmpty);
    final missing = result.missingItems.single;
    expect(missing.missingStatus, AiMissingStatus.partial);
    expect(missing.missingQuantity?.unit, MeasurementUnit.gram);
    expect(missing.missingQuantity?.millis, 200);
  });

  test('validates and saves AI recipes, rejects exclusions, and clears results on account switch', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    final owner = OwnerContext.authenticated(ownerId: 'u-save');
    final ownerProvider = _StaticOwnerProvider(owner);
    final pantryRepo = DriftPantryRepository(
      database: db,
      ownerContextProvider: ownerProvider,
      idGenerator: UuidV4Generator(),
    );
    await pantryRepo.ensureStarterCatalog();

    final dishWithMissingQty = AiSuggestedDish(
      name: 'Đậu phụ om nấm',
      servings: 2,
      estimatedMinutes: 20,
      ingredients: const [
        AiDishIngredient(
          name: 'Đậu phụ',
          rawUnit: 'vừa đủ', // invalid/missing quantity
        ),
      ],
      missingIngredients: const [],
      steps: const ['Om đậu phụ 15 phút.'],
    );

    final starterIngredients = await pantryRepo.listIngredients();
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        ownerContextProvider.overrideWith(() => _TestOwnerNotifier(owner)),
        pantryRepositoryProvider.overrideWithValue(pantryRepo),
        pantryIngredientsProvider.overrideWithValue(
          AsyncData(starterIngredients),
        ),
        pantryLotsProvider.overrideWithValue(const AsyncData([])),
        networkCheckerProvider.overrideWithValue(_AlwaysOnlineChecker()),
        aiSuggestionGatewayProvider.overrideWithValue(
          _SingleDishGateway(dishWithMissingQty),
        ),
      ],
    );
    addTearDown(container.dispose);

    final controller = container.read(aiSuggestionsControllerProvider.notifier);
    await controller.generateSuggestion(
      const AiSuggestionRequest(
        availableIngredients: [],
        servings: 2,
        maxMinutes: 20,
        dietaryPreference: 'Món chay',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));

    // Attempt save before fixing missing quantity -> blocked.
    final blockedResult = await controller.saveDishToNotebook();
    expect(blockedResult.isFailure, isTrue);
    expect(
      container.read(aiSuggestionsControllerProvider).saveErrorMessage,
      contains('Đậu phụ'),
    );

    // Setting an incompatible unit (g for starter Tofu whose unit is piece) is also blocked.
    final currentItem = container
        .read(aiSuggestionsControllerProvider)
        .editableIngredients
        .single;
    controller.updateIngredientAt(
      0,
      currentItem.copyWith(
        quantity: ExactQuantity.fromDecimal(200, MeasurementUnit.gram),
      ),
    );
    final conflictResult = await controller.saveDishToNotebook();
    expect(conflictResult.isFailure, isTrue);

    // Fix quantity to 2 pieces (compatible with starter Tofu) -> saves AI recipe.
    controller.updateIngredientAt(
      0,
      currentItem.copyWith(
        quantity: ExactQuantity.fromDecimal(2, MeasurementUnit.piece),
      ),
    );

    final savedResult = await controller.saveDishToNotebook();
    expect(
      savedResult.isSuccess,
      isTrue,
      reason: container.read(aiSuggestionsControllerProvider).saveErrorMessage,
    );
    final savedRecipe = savedResult.valueOrNull!;
    expect(savedRecipe.source, RecipeSource.ai);
    expect(savedRecipe.hasCompleteCalculationData, isTrue);

    // Verify persistence in Drift recipe repository.
    final recipeRepo = DriftRecipeRepository(
      database: db,
      ownerContextProvider: ownerProvider,
      idGenerator: UuidV4Generator(),
    );
    final loaded = await recipeRepo.findById(savedRecipe.id);
    expect(loaded, isNotNull);
    expect(loaded!.name, 'Đậu phụ om nấm');
    expect(loaded.ingredients.single.quantity?.toDouble(), 2);

    await controller.generateSuggestion(
      const AiSuggestionRequest(
        availableIngredients: [],
        servings: 2,
        maxMinutes: 20,
        dietaryPreference: 'Món chay',
        excludedIngredients: ['nấm'],
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(container.read(aiSuggestionsControllerProvider).excludedViolations, [
      'nấm',
    ]);
    controller.updateIngredientAt(
      0,
      currentItem.copyWith(
        quantity: ExactQuantity.fromDecimal(2, MeasurementUnit.piece),
      ),
    );
    expect((await controller.saveDishToNotebook()).isFailure, isTrue);
    expect(
      container.read(aiSuggestionsControllerProvider).saveErrorMessage,
      contains('thành phần cần tránh'),
    );
    expect(await recipeRepo.listRecipes(), hasLength(1));

    container
        .read(ownerContextProvider.notifier)
        .setOwner(OwnerContext.authenticated(ownerId: 'u-other'));
    final resetState = container.read(aiSuggestionsControllerProvider);
    expect(resetState.status, AiSuggestionStatus.idle);
    expect(resetState.resultDish, isNull);
    expect(resetState.editableIngredients, isEmpty);
    expect(resetState.lastRequest, isNull);
  });
}
