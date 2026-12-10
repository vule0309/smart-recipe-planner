import '../../../core/quantity/exact_quantity.dart';
import '../../../core/time/local_date.dart';
import '../../pantry/domain/pantry_lot.dart';
import 'meal_entry.dart';

enum MealIngredientCheckStatus { sufficient, missing }

enum MealCheckOverallStatus { empty, sufficient, missing, incompleteData }

/// Aggregated check result for a single standardized ingredient in a meal.
class MealIngredientCheckItem {
  const MealIngredientCheckItem({
    required this.ingredientId,
    required this.displayName,
    required this.requiredQuantity,
    required this.availableQuantity,
    required this.missingQuantity,
    required this.status,
  });

  final String ingredientId;
  final String displayName;
  final ExactQuantity requiredQuantity;
  final ExactQuantity availableQuantity;
  final ExactQuantity missingQuantity;
  final MealIngredientCheckStatus status;
}

/// Non-optional ingredient lacking canonical ID or quantity, preventing
/// automatic "sufficient" confirmation.
class MealUncheckableIngredient {
  const MealUncheckableIngredient({
    required this.recipeName,
    required this.displayName,
    required this.reason,
  });

  final String recipeName;
  final String displayName;
  final String reason;
}

/// Optional ingredient or seasoning surfaced for manual user verification.
class MealOptionalCheckItem {
  const MealOptionalCheckItem({
    required this.recipeName,
    required this.displayName,
    this.note,
  });

  final String recipeName;
  final String displayName;
  final String? note;
}

/// Full ingredient check summary for a single meal slot on a specific date.
class MealCheckSummary {
  const MealCheckSummary({
    required this.overallStatus,
    required this.items,
    required this.uncheckableItems,
    required this.optionalItems,
    required this.cookedEntries,
    required this.pendingEntries,
  });

  final MealCheckOverallStatus overallStatus;
  final List<MealIngredientCheckItem> items;
  final List<MealUncheckableIngredient> uncheckableItems;
  final List<MealOptionalCheckItem> optionalItems;
  final List<MealEntry> cookedEntries;
  final List<MealEntry> pendingEntries;
}

/// Pure-Dart calculator checking a single meal's uncooked dishes against
/// currently usable (non-expired) pantry lots.
class MealIngredientChecker {
  const MealIngredientChecker();

  MealCheckSummary checkMeal({
    required List<MealEntry> mealEntries,
    required List<PantryLot> pantryLots,
    required LocalDate today,
  }) {
    final cookedEntries = mealEntries
        .where((e) => e.cookingStatus == MealCookingStatus.cooked)
        .toList(growable: false);
    final pendingEntries = mealEntries
        .where((e) => e.cookingStatus != MealCookingStatus.cooked)
        .toList(growable: false);

    if (pendingEntries.isEmpty) {
      return MealCheckSummary(
        overallStatus: MealCheckOverallStatus.empty,
        items: const [],
        uncheckableItems: const [],
        optionalItems: const [],
        cookedEntries: cookedEntries,
        pendingEntries: pendingEntries,
      );
    }

    final requiredByIngredient = <String, _AggregatedNeed>{};
    final uncheckable = <MealUncheckableIngredient>[];
    final optionalItems = <MealOptionalCheckItem>[];

    for (final entry in pendingEntries) {
      final snapshot = entry.snapshot;
      for (final ing in snapshot.ingredients) {
        if (!ing.isQuantifiedAndStandardized) {
          if (ing.isOptional) {
            optionalItems.add(
              MealOptionalCheckItem(
                recipeName: snapshot.recipeName,
                displayName: ing.displayName,
                note: ing.note,
              ),
            );
          } else {
            uncheckable.add(
              MealUncheckableIngredient(
                recipeName: snapshot.recipeName,
                displayName: ing.displayName,
                reason: 'Thiếu định lượng hoặc chưa chuẩn hóa nguyên liệu',
              ),
            );
          }
          continue;
        }

        final scaled = ing.baseQuantity!.scaleByServings(
          baseServings: snapshot.baseServings,
          targetServings: entry.plannedServings,
        );
        final id = ing.ingredientId!;
        final existing = requiredByIngredient[id];
        if (existing == null) {
          requiredByIngredient[id] = _AggregatedNeed(
            ingredientId: id,
            displayName: ing.displayName,
            quantity: scaled,
          );
        } else {
          if (!existing.quantity.unit.isCompatibleWith(scaled.unit)) {
            uncheckable.add(
              MealUncheckableIngredient(
                recipeName: snapshot.recipeName,
                displayName: ing.displayName,
                reason:
                    'Đơn vị ${scaled.unit.labelVi} không tương thích với ${existing.quantity.unit.labelVi}',
              ),
            );
          } else {
            final unit = existing.quantity.unit;
            final total =
                existing.quantity.convertTo(unit.canonicalUnit) + scaled;
            existing.quantity = total.inPreferredUnit(unit);
          }
        }
      }
    }

    final items = <MealIngredientCheckItem>[];
    var hasMissing = false;

    for (final need in requiredByIngredient.values) {
      final targetUnit = need.quantity.unit;
      final canonicalUnit = targetUnit.canonicalUnit;
      final required = need.quantity.convertTo(canonicalUnit);
      var available = ExactQuantity.fromMillis(0, canonicalUnit);

      for (final lot in pantryLots) {
        if (lot.isDeleted || lot.quantityMillis <= 0) continue;
        if (lot.ingredientId != need.ingredientId) continue;
        if (lot.isExpiredOn(today)) continue;
        if (!lot.unit.isCompatibleWith(targetUnit)) continue;
        available = available + lot.quantity;
      }

      final isSufficient = available.millis >= required.millis;
      final missing = isSufficient
          ? ExactQuantity.fromMillis(0, targetUnit)
          : (required - available).inPreferredUnit(targetUnit);

      if (!isSufficient) {
        hasMissing = true;
      }

      items.add(
        MealIngredientCheckItem(
          ingredientId: need.ingredientId,
          displayName: need.displayName,
          requiredQuantity: need.quantity,
          availableQuantity: available.inPreferredUnit(targetUnit),
          missingQuantity: missing,
          status: isSufficient
              ? MealIngredientCheckStatus.sufficient
              : MealIngredientCheckStatus.missing,
        ),
      );
    }

    final MealCheckOverallStatus overallStatus;
    if (uncheckable.isNotEmpty) {
      overallStatus = MealCheckOverallStatus.incompleteData;
    } else if (hasMissing) {
      overallStatus = MealCheckOverallStatus.missing;
    } else {
      overallStatus = MealCheckOverallStatus.sufficient;
    }

    return MealCheckSummary(
      overallStatus: overallStatus,
      items: items,
      uncheckableItems: uncheckable,
      optionalItems: optionalItems,
      cookedEntries: cookedEntries,
      pendingEntries: pendingEntries,
    );
  }
}

class _AggregatedNeed {
  _AggregatedNeed({
    required this.ingredientId,
    required this.displayName,
    required this.quantity,
  });

  final String ingredientId;
  final String displayName;
  ExactQuantity quantity;
}
