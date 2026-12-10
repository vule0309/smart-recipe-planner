import 'dart:math';

import '../../../core/errors/app_failure.dart';
import '../../../core/quantity/exact_quantity.dart';
import '../../../core/time/local_date.dart';
import '../../pantry/domain/pantry_lot.dart';

/// Deduction plan for a single [PantryLot].
class LotAllocation {
  const LotAllocation({
    required this.lot,
    required this.deducted,
    required this.remaining,
  });

  final PantryLot lot;
  final ExactQuantity deducted;
  final ExactQuantity remaining;
}

/// Pure-Dart FEFO lot allocator: consumes usable (non-expired) lots in order
/// of earliest expiry date, placing unknown-expiry lots last.
class LotAllocator {
  const LotAllocator();

  List<LotAllocation> allocate({
    required String ingredientId,
    required String displayName,
    required ExactQuantity requiredQuantity,
    required List<PantryLot> allLots,
    required LocalDate today,
  }) {
    if (requiredQuantity.isNegative) {
      throw const ValidationFailure('Lượng sử dụng thực tế không được âm.');
    }
    if (requiredQuantity.isZero) {
      return const [];
    }

    final usableLots = allLots
        .where(
          (lot) =>
              !lot.isDeleted &&
              lot.ingredientId == ingredientId &&
              lot.quantityMillis > 0 &&
              !lot.isExpiredOn(today) &&
              lot.unit.isCompatibleWith(requiredQuantity.unit),
        )
        .toList();

    usableLots.sort(_compareLotsForConsumption);

    final canonicalUnit = requiredQuantity.unit.canonicalUnit;
    var remainingMillis = requiredQuantity.convertTo(canonicalUnit).millis;
    final allocations = <LotAllocation>[];

    for (final lot in usableLots) {
      if (remainingMillis == 0) break;

      final availableMillis = lot.quantity.convertTo(canonicalUnit).millis;
      final deductedMillis = min(remainingMillis, availableMillis);
      final deducted = ExactQuantity.fromMillis(
        deductedMillis,
        canonicalUnit,
      ).inPreferredUnit(lot.unit);
      final remaining = ExactQuantity.fromMillis(
        availableMillis - deductedMillis,
        canonicalUnit,
      ).convertTo(deducted.unit);
      allocations.add(
        LotAllocation(lot: lot, deducted: deducted, remaining: remaining),
      );
      remainingMillis -= deductedMillis;
    }

    if (remainingMillis > 0) {
      final remaining = ExactQuantity.fromMillis(
        remainingMillis,
        canonicalUnit,
      ).inPreferredUnit(requiredQuantity.unit);
      throw ConflictFailure(
        'Không đủ $displayName còn hạn trong kho (còn thiếu ${remaining.formatDisplay(maxDecimals: 3)}).',
        code: 'insufficient_stock',
      );
    }

    return allocations;
  }

  static int _compareLotsForConsumption(PantryLot a, PantryLot b) {
    final expA = a.expiryDate;
    final expB = b.expiryDate;
    if (expA != null && expB == null) return -1;
    if (expA == null && expB != null) return 1;
    if (expA != null && expB != null) {
      final cmp = expA.compareTo(expB);
      if (cmp != 0) return cmp;
    }
    final createdCmp = a.createdAtUtc.compareTo(b.createdAtUtc);
    if (createdCmp != 0) return createdCmp;
    return a.id.compareTo(b.id);
  }
}
