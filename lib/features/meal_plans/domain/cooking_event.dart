import '../../../core/quantity/exact_quantity.dart';
import '../../../core/quantity/measurement_unit.dart';

/// Lifecycle state of a [CookingEvent].
enum CookingEventStatus { confirmed, undone, rejectedByServer, cancelled }

/// User-confirmed actual quantity used for an ingredient when cooking a dish.
class ActualIngredientUsage {
  const ActualIngredientUsage({
    required this.ingredientId,
    required this.displayName,
    required this.quantity,
  });

  final String ingredientId;
  final String displayName;
  final ExactQuantity quantity;

  Map<String, dynamic> toJson() => {
    'ingredientId': ingredientId,
    'displayName': displayName,
    'quantityMillis': quantity.millis,
    'unit': quantity.unit.code,
  };
}

/// Recorded event of confirming a scheduled [MealEntry] as cooked.
class CookingEvent {
  const CookingEvent({
    required this.id,
    required this.ownerId,
    required this.mealEntryId,
    required this.status,
    required this.actualUsagesJson,
    required this.createdAtUtc,
    required this.updatedAtUtc,
  });

  final String id;
  final String ownerId;
  final String mealEntryId;
  final CookingEventStatus status;
  final String actualUsagesJson;
  final DateTime createdAtUtc;
  final DateTime updatedAtUtc;
}

/// Per-lot inventory deduction or reversal entry linked to a [CookingEvent].
class StockMovement {
  const StockMovement({
    required this.id,
    required this.ownerId,
    required this.cookingEventId,
    required this.pantryLotId,
    required this.ingredientId,
    required this.deltaMillis,
    required this.unit,
    required this.createdAtUtc,
    this.reversedMovementId,
  });

  final String id;
  final String ownerId;
  final String cookingEventId;
  final String pantryLotId;
  final String ingredientId;

  /// Negative for deduction, positive for undo restoration.
  final int deltaMillis;
  final MeasurementUnit unit;
  final String? reversedMovementId;
  final DateTime createdAtUtc;
}
