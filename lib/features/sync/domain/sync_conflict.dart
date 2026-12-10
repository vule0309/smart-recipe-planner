import '../../../core/quantity/exact_quantity.dart';
import '../../meal_plans/domain/cooking_event.dart';
import '../../meal_plans/domain/meal_entry.dart';
import 'outbox_entry.dart';

/// Requested vs current pantry quantity for a single ingredient in a rejected cooking event.
class SyncConflictIngredientStatus {
  const SyncConflictIngredientStatus({
    required this.ingredientId,
    required this.displayName,
    required this.requestedQuantity,
    required this.availableQuantity,
    required this.isSufficient,
  });

  final String ingredientId;
  final String displayName;
  final ExactQuantity requestedQuantity;
  final ExactQuantity availableQuantity;
  final bool isSufficient;
}

/// Represents a rejected sync operation requiring user reconciliation.
class SyncConflictItem {
  const SyncConflictItem({
    required this.rejectedOperation,
    required this.mealEntryId,
    required this.dishName,
    required this.mealDateIso,
    required this.mealSlot,
    required this.ingredients,
    required this.hasDependentOperations,
    this.cookingEvent,
  });

  final OutboxEntry rejectedOperation;
  final String mealEntryId;
  final String dishName;
  final String mealDateIso;
  final MealSlot mealSlot;
  final List<SyncConflictIngredientStatus> ingredients;
  final bool hasDependentOperations;
  final CookingEvent? cookingEvent;

  String get reasonMessage =>
      rejectedOperation.errorMessage ??
      'Thao tác bị máy chủ từ chối (${rejectedOperation.errorCode ?? 'conflict'}).';

  bool get allIngredientsSufficient =>
      ingredients.every((item) => item.isSufficient);
}

/// Pure-Dart repository contract for inspecting and resolving rejected sync operations.
abstract interface class SyncReconciliationRepository {
  Future<List<SyncConflictItem>> listConflicts();

  Stream<List<SyncConflictItem>> watchConflicts();

  Future<void> cancelRejectedCooking(String rejectedOperationId);

  Future<CookingEvent> resubmitRejectedCooking({
    required String rejectedOperationId,
    required List<ActualIngredientUsage> adjustedUsages,
    String? newOperationId,
  });
}
