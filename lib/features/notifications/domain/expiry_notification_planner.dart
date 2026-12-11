import '../../../core/time/local_date.dart';
import '../../pantry/domain/pantry_summary.dart';

/// Deterministic local notification request planned for a single pantry lot.
class ScheduledExpiryNotification {
  const ScheduledExpiryNotification({
    required this.notificationId,
    required this.lotId,
    required this.ingredientId,
    required this.title,
    required this.body,
    required this.scheduledLocal,
    required this.payload,
  });

  final int notificationId;
  final String lotId;
  final String ingredientId;
  final String title;
  final String body;
  final DateTime scheduledLocal;
  final String payload;
}

/// Pure-Dart planner computing expiry reminder notifications from pantry lots.
class ExpiryNotificationPlanner {
  const ExpiryNotificationPlanner();

  /// Computes deterministic notification schedules for active, non-expired
  /// pantry lots with known expiry dates.
  List<ScheduledExpiryNotification> plan({
    required List<IngredientPantrySummary> summaries,
    required int warningDays,
    required DateTime nowLocal,
    int reminderHour = 8,
    int reminderMinute = 0,
  }) {
    if (warningDays <= 0) return const [];

    final today = LocalDate(nowLocal.year, nowLocal.month, nowLocal.day);
    final planned = <ScheduledExpiryNotification>[];

    for (final summary in summaries) {
      for (final lot in summary.lots) {
        if (lot.isDeleted || lot.quantityMillis <= 0) continue;
        final expiry = lot.expiryDate;
        if (expiry == null) continue;
        if (expiry.isBefore(today)) continue;

        final daysLeft = today.daysUntil(expiry);
        final notifyDate = expiry.addDays(-warningDays);
        var scheduledLocal = DateTime(
          notifyDate.year,
          notifyDate.month,
          notifyDate.day,
          reminderHour,
          reminderMinute,
        );

        if (!scheduledLocal.isAfter(nowLocal)) {
          // Lot is already inside the warning window (or expires today):
          // schedule shortly after now so user still gets a reminder.
          scheduledLocal = nowLocal.add(const Duration(minutes: 1));
        }

        final expiryText = _formatDateVi(expiry);
        final qtyText = lot.quantity.formatDisplay();
        final body = daysLeft == 0
            ? 'Lô $qtyText hết hạn hôm nay ($expiryText).'
            : 'Lô $qtyText sẽ hết hạn vào $expiryText (còn $daysLeft ngày).';

        planned.add(
          ScheduledExpiryNotification(
            notificationId: stableNotificationIdForLot(lot.id),
            lotId: lot.id,
            ingredientId: summary.ingredient.id,
            title: 'Nhắc hạn: ${summary.ingredient.name}',
            body: body,
            scheduledLocal: scheduledLocal,
            payload: 'pantry:${summary.ingredient.id}:${lot.id}',
          ),
        );
      }
    }

    planned.sort((a, b) => a.scheduledLocal.compareTo(b.scheduledLocal));
    return planned;
  }

  /// Stable positive 31-bit FNV-1a hash so lot IDs map consistently across runs.
  static int stableNotificationIdForLot(String lotId) {
    const int fnvOffsetBasis = 0x811c9dc5;
    const int fnvPrime = 0x01000193;
    var hash = fnvOffsetBasis;
    for (final unit in lotId.codeUnits) {
      hash ^= unit;
      hash = (hash * fnvPrime) & 0x7fffffff;
    }
    return hash == 0 ? 1 : hash;
  }

  static String _formatDateVi(LocalDate date) {
    final d = date.day.toString().padLeft(2, '0');
    final m = date.month.toString().padLeft(2, '0');
    return '$d/$m/${date.year}';
  }
}
