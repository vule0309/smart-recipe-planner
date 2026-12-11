import '../../../core/time/local_date.dart';
import '../../recipes/domain/recipe.dart';
import 'cooking_event.dart';
import 'meal_entry.dart';

/// Pure-Dart repository contract for weekly meal planning.
abstract interface class MealPlanRepository {
  Future<List<MealEntry>> listWeek(LocalDate weekStartMonday);

  Stream<List<MealEntry>> watchWeek(LocalDate weekStartMonday);

  Stream<List<MealEntry>> watchRange(
    LocalDate startInclusive,
    LocalDate endInclusive,
  );

  Future<MealEntry?> findById(String entryId);

  Future<MealEntry> addMealEntry({
    required LocalDate mealDate,
    required MealSlot mealSlot,
    required Recipe recipe,
    int? plannedServings,
  });

  Future<MealEntry> updateServings(String entryId, int plannedServings);

  Future<MealEntry> replaceRecipe(
    String entryId,
    Recipe newRecipe, {
    int? plannedServings,
  });

  Future<void> removeMealEntry(String entryId);

  Future<CookingEvent> confirmCooked({
    required String entryId,
    required List<ActualIngredientUsage> actualUsages,
    LocalDate? today,
    String? operationId,
  });

  Future<CookingEvent> undoCooked(String entryId, {String? operationId});
}
