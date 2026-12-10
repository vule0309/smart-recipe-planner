import 'dart:convert';

import '../../../core/quantity/exact_quantity.dart';
import '../../../core/quantity/measurement_unit.dart';
import '../../../core/time/local_date.dart';
import '../../recipes/domain/recipe.dart';

/// Daily meal slots in the weekly planner.
enum MealSlot {
  breakfast('Sáng'),
  lunch('Trưa'),
  dinner('Tối');

  const MealSlot(this.labelVi);
  final String labelVi;
}

/// Domain cooking state for a [MealEntry], separate from sync outbox state.
enum MealCookingStatus { planned, cooked, needsSyncResolution }

/// Immutable snapshot of a recipe ingredient captured when added to a meal.
class MealIngredientSnapshot {
  const MealIngredientSnapshot({
    required this.displayName,
    required this.isOptional,
    required this.sortOrder,
    this.ingredientId,
    this.quantityMillis,
    this.unit,
    this.note,
  });

  factory MealIngredientSnapshot.fromRecipeIngredient(RecipeIngredient item) {
    return MealIngredientSnapshot(
      ingredientId: item.ingredientId,
      displayName: item.displayName,
      quantityMillis: item.quantityMillis,
      unit: item.unit,
      isOptional: item.isOptional,
      note: item.note,
      sortOrder: item.sortOrder,
    );
  }

  factory MealIngredientSnapshot.fromJson(Map<String, dynamic> json) {
    final unitCode = json['unit'] as String?;
    return MealIngredientSnapshot(
      ingredientId: json['ingredientId'] as String?,
      displayName: json['displayName'] as String,
      quantityMillis: json['quantityMillis'] as int?,
      unit: unitCode == null ? null : MeasurementUnit.fromCode(unitCode),
      isOptional: json['isOptional'] as bool? ?? false,
      note: json['note'] as String?,
      sortOrder: json['sortOrder'] as int? ?? 0,
    );
  }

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

  ExactQuantity? get baseQuantity => (quantityMillis != null && unit != null)
      ? ExactQuantity.fromMillis(quantityMillis!, unit!)
      : null;

  Map<String, dynamic> toJson() => {
    'ingredientId': ingredientId,
    'displayName': displayName,
    'quantityMillis': quantityMillis,
    'unit': unit?.code,
    'isOptional': isOptional,
    'note': note,
    'sortOrder': sortOrder,
  };
}

/// Immutable snapshot of a cooking step captured when added to a meal.
class MealStepSnapshot {
  const MealStepSnapshot({required this.stepNumber, required this.instruction});

  factory MealStepSnapshot.fromJson(Map<String, dynamic> json) {
    return MealStepSnapshot(
      stepNumber: json['stepNumber'] as int,
      instruction: json['instruction'] as String,
    );
  }

  final int stepNumber;
  final String instruction;

  Map<String, dynamic> toJson() => {
    'stepNumber': stepNumber,
    'instruction': instruction,
  };
}

/// Self-contained recipe snapshot stored inside a [MealEntry] so notebook edits
/// or deletions never alter historical or scheduled meal entries.
class MealRecipeSnapshot {
  const MealRecipeSnapshot({
    required this.recipeName,
    required this.baseServings,
    required this.ingredients,
    required this.steps,
    this.sourceRecipeId,
    this.estimatedMinutes,
  });

  factory MealRecipeSnapshot.fromRecipe(Recipe recipe) {
    return MealRecipeSnapshot(
      sourceRecipeId: recipe.id,
      recipeName: recipe.name,
      baseServings: recipe.baseServings,
      estimatedMinutes: recipe.estimatedMinutes,
      ingredients: recipe.ingredients
          .map(MealIngredientSnapshot.fromRecipeIngredient)
          .toList(growable: false),
      steps: recipe.steps
          .map(
            (s) => MealStepSnapshot(
              stepNumber: s.stepNumber,
              instruction: s.instruction,
            ),
          )
          .toList(growable: false),
    );
  }

  factory MealRecipeSnapshot.fromJsonString(String raw) {
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final rawIngredients = map['ingredients'] as List<dynamic>? ?? const [];
    final rawSteps = map['steps'] as List<dynamic>? ?? const [];
    return MealRecipeSnapshot(
      sourceRecipeId: map['sourceRecipeId'] as String?,
      recipeName: map['recipeName'] as String,
      baseServings: map['baseServings'] as int,
      estimatedMinutes: map['estimatedMinutes'] as int?,
      ingredients: rawIngredients
          .map(
            (e) => MealIngredientSnapshot.fromJson(e as Map<String, dynamic>),
          )
          .toList(growable: false),
      steps: rawSteps
          .map((e) => MealStepSnapshot.fromJson(e as Map<String, dynamic>))
          .toList(growable: false),
    );
  }

  final String? sourceRecipeId;
  final String recipeName;
  final int baseServings;
  final int? estimatedMinutes;
  final List<MealIngredientSnapshot> ingredients;
  final List<MealStepSnapshot> steps;

  String toJsonString() => jsonEncode({
    'sourceRecipeId': sourceRecipeId,
    'recipeName': recipeName,
    'baseServings': baseServings,
    'estimatedMinutes': estimatedMinutes,
    'ingredients': ingredients.map((e) => e.toJson()).toList(growable: false),
    'steps': steps.map((e) => e.toJson()).toList(growable: false),
  });
}

/// Scheduled dish entry within a specific day and [MealSlot].
class MealEntry {
  const MealEntry({
    required this.id,
    required this.ownerId,
    required this.mealDate,
    required this.mealSlot,
    required this.plannedServings,
    required this.snapshot,
    required this.cookingStatus,
    required this.createdAtUtc,
    required this.updatedAtUtc,
    this.version,
    this.isDeleted = false,
  });

  final String id;
  final String ownerId;
  final LocalDate mealDate;
  final MealSlot mealSlot;
  final int plannedServings;
  final MealRecipeSnapshot snapshot;
  final MealCookingStatus cookingStatus;
  final int? version;
  final bool isDeleted;
  final DateTime createdAtUtc;
  final DateTime updatedAtUtc;

  bool get canModifyOrDelete => cookingStatus == MealCookingStatus.planned;
}
