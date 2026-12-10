import '../../../core/quantity/exact_quantity.dart';
import '../../../core/quantity/measurement_unit.dart';
import '../../../core/time/local_date.dart';

/// A single inventory batch for an [Ingredient], supporting multiple lots with
/// independent quantities and optional local expiry dates.
class PantryLot {
  const PantryLot({
    required this.id,
    required this.ownerId,
    required this.ingredientId,
    required this.quantityMillis,
    required this.unit,
    required this.hasHistory,
    required this.createdAtUtc,
    required this.updatedAtUtc,
    this.expiryDate,
    this.version,
    this.isDeleted = false,
  });

  final String id;
  final String ownerId;
  final String ingredientId;

  /// Remaining quantity in milli-units of [unit]; never negative.
  final int quantityMillis;
  final MeasurementUnit unit;

  /// Optional local calendar expiry date; null means unknown expiry.
  final LocalDate? expiryDate;

  /// Whether this lot is referenced by consumption/adjustment history.
  /// Lots with history cannot be hard-deleted; they must be adjusted to 0 or archived.
  final bool hasHistory;

  final int? version;
  final bool isDeleted;
  final DateTime createdAtUtc;
  final DateTime updatedAtUtc;

  ExactQuantity get quantity => ExactQuantity.fromMillis(quantityMillis, unit);

  bool isExpiredOn(LocalDate today) {
    final expiry = expiryDate;
    if (expiry == null) return false;
    return expiry.isBefore(today);
  }

  bool isExpiringSoonOn(LocalDate today, {required int warningDays}) {
    final expiry = expiryDate;
    if (expiry == null || isExpiredOn(today)) return false;
    return today.daysUntil(expiry) <= warningDays;
  }

  PantryExpiryStatus expiryStatusOn(
    LocalDate today, {
    required int warningDays,
  }) {
    if (expiryDate == null) return PantryExpiryStatus.unknown;
    if (isExpiredOn(today)) return PantryExpiryStatus.expired;
    if (isExpiringSoonOn(today, warningDays: warningDays)) {
      return PantryExpiryStatus.expiringSoon;
    }
    return PantryExpiryStatus.usable;
  }
}

/// Expiry classification for UI filtering and alerts.
enum PantryExpiryStatus { usable, expiringSoon, expired, unknown }

/// Filter options for viewing pantry items by expiry status.
enum PantryFilter {
  all('Tất cả'),
  expiringSoon('Sắp hết hạn'),
  expired('Đã hết hạn'),
  unknownExpiry('Chưa rõ hạn');

  const PantryFilter(this.labelVi);
  final String labelVi;
}
