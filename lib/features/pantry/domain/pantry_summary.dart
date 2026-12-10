import '../../../core/quantity/exact_quantity.dart';
import '../../../core/time/local_date.dart';
import 'ingredient.dart';
import 'pantry_lot.dart';

/// Aggregated view of an [Ingredient] and all of its active [PantryLot]s.
class IngredientPantrySummary {
  IngredientPantrySummary({required this.ingredient, required this.lots})
    : totalQuantity = _computeTotal(ingredient, lots),
      nearestExpiry = _findNearestExpiry(lots);

  final Ingredient ingredient;
  final List<PantryLot> lots;
  final ExactQuantity totalQuantity;
  final LocalDate? nearestExpiry;

  int get lotCount => lots.length;

  bool hasExpiredOn(LocalDate today) =>
      lots.any((lot) => lot.quantityMillis > 0 && lot.isExpiredOn(today));

  bool hasExpiringSoonOn(LocalDate today, {required int warningDays}) =>
      lots.any(
        (lot) =>
            lot.quantityMillis > 0 &&
            lot.isExpiringSoonOn(today, warningDays: warningDays),
      );

  bool hasUnknownExpiry() =>
      lots.any((lot) => lot.quantityMillis > 0 && lot.expiryDate == null);

  bool matchesFilter(
    PantryFilter filter,
    LocalDate today, {
    required int warningDays,
  }) {
    return switch (filter) {
      PantryFilter.all => true,
      PantryFilter.expiringSoon => hasExpiringSoonOn(
        today,
        warningDays: warningDays,
      ),
      PantryFilter.expired => hasExpiredOn(today),
      PantryFilter.unknownExpiry => hasUnknownExpiry(),
    };
  }

  static ExactQuantity _computeTotal(
    Ingredient ingredient,
    List<PantryLot> lots,
  ) {
    var total = ExactQuantity.fromMillis(0, ingredient.defaultUnit);
    for (final lot in lots) {
      total = total + lot.quantity;
    }
    return total;
  }

  static LocalDate? _findNearestExpiry(List<PantryLot> lots) {
    LocalDate? nearest;
    for (final lot in lots) {
      if (lot.quantityMillis <= 0) continue;
      final expiry = lot.expiryDate;
      if (expiry == null) continue;
      if (nearest == null || expiry.isBefore(nearest)) {
        nearest = expiry;
      }
    }
    return nearest;
  }
}
