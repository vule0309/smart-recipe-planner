import '../../../core/quantity/exact_quantity.dart';
import '../../../core/quantity/measurement_unit.dart';
import '../../../core/time/local_date.dart';
import 'ingredient.dart';
import 'pantry_lot.dart';

/// Pure-Dart repository contract for canonical ingredients and multi-lot pantry.
abstract interface class PantryRepository {
  Future<void> ensureStarterCatalog();

  Future<List<Ingredient>> listIngredients();

  Stream<List<Ingredient>> watchIngredients();

  Future<Ingredient?> findIngredientById(String ingredientId);

  Future<Ingredient> createIngredient({
    required String name,
    required MeasurementUnit defaultUnit,
  });

  Future<List<PantryLot>> listLots({String? ingredientId});

  Stream<List<PantryLot>> watchLots({String? ingredientId});

  Future<PantryLot> addLot({
    required String ingredientId,
    required ExactQuantity quantity,
    LocalDate? expiryDate,
  });

  Future<PantryLot> updateLot({
    required String lotId,
    required ExactQuantity quantity,
    LocalDate? expiryDate,
  });

  /// Deletes a lot if it has no consumption history; otherwise sets remaining
  /// quantity to zero (adjust) while preserving history for audit/undo.
  Future<void> removeOrZeroLot(String lotId);
}
