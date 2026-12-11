import '../../../core/quantity/exact_quantity.dart';
import '../../../core/quantity/measurement_unit.dart';

/// Origin of a saved recipe.
enum RecipeSource { manual, ai }

/// Single ingredient requirement inside a [Recipe].
class RecipeIngredient {
  const RecipeIngredient({
    required this.id,
    required this.recipeId,
    required this.displayName,
    required this.isOptional,
    required this.sortOrder,
    this.ingredientId,
    this.quantityMillis,
    this.unit,
    this.note,
  });

  final String id;
  final String recipeId;

  /// Canonical [Ingredient.id] from the owner's catalog when mapped.
  final String? ingredientId;
  final String displayName;
  final int? quantityMillis;
  final MeasurementUnit? unit;
  final bool isOptional;
  final String? note;
  final int sortOrder;

  bool get isQuantifiedAndStandardized =>
      ingredientId != null &&
      quantityMillis != null &&
      quantityMillis! > 0 &&
      unit != null;

  ExactQuantity? get quantity => (quantityMillis != null && unit != null)
      ? ExactQuantity.fromMillis(quantityMillis!, unit!)
      : null;
}

/// Ordered cooking instruction step inside a [Recipe].
class RecipeStep {
  const RecipeStep({
    required this.id,
    required this.recipeId,
    required this.stepNumber,
    required this.instruction,
  });

  final String id;
  final String recipeId;
  final int stepNumber;
  final String instruction;
}

/// Complete recipe stored in the user's local notebook.
class Recipe {
  const Recipe({
    required this.id,
    required this.ownerId,
    required this.name,
    required this.baseServings,
    required this.isFavorite,
    required this.source,
    required this.ingredients,
    required this.steps,
    required this.createdAtUtc,
    required this.updatedAtUtc,
    this.estimatedMinutes,
    this.version,
    this.isDeleted = false,
  });

  final String id;
  final String ownerId;
  final String name;
  final int baseServings;
  final int? estimatedMinutes;
  final bool isFavorite;
  final RecipeSource source;
  final List<RecipeIngredient> ingredients;
  final List<RecipeStep> steps;
  final int? version;
  final bool isDeleted;
  final DateTime createdAtUtc;
  final DateTime updatedAtUtc;

  bool get hasUnquantifiedRequiredIngredients => ingredients.any(
    (item) => !item.isOptional && !item.isQuantifiedAndStandardized,
  );

  bool get hasCompleteCalculationData =>
      ingredients.isNotEmpty && !hasUnquantifiedRequiredIngredients;
}

/// Input draft for creating or updating a recipe.
class RecipeIngredientDraft {
  const RecipeIngredientDraft({
    required this.displayName,
    this.ingredientId,
    this.quantity,
    this.isOptional = false,
    this.note,
  });

  final String? ingredientId;
  final String displayName;
  final ExactQuantity? quantity;
  final bool isOptional;
  final String? note;
}

class RecipeDraft {
  const RecipeDraft({
    required this.name,
    required this.baseServings,
    required this.ingredients,
    required this.steps,
    this.estimatedMinutes,
    this.isFavorite = false,
    this.source = RecipeSource.manual,
  });

  final String name;
  final int baseServings;
  final int? estimatedMinutes;
  final bool isFavorite;
  final RecipeSource source;
  final List<RecipeIngredientDraft> ingredients;
  final List<String> steps;
}
