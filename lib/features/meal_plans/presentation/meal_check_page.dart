import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/local_date.dart';
import '../../pantry/presentation/pantry_controller.dart';
import '../domain/meal_entry.dart';
import '../domain/meal_ingredient_checker.dart';
import 'meal_plan_controller.dart';

/// Displays ingredient sufficiency for a single `(mealDate, mealSlot)` against
/// currently non-expired pantry lots.
class MealCheckPage extends ConsumerWidget {
  const MealCheckPage({
    required this.mealDate,
    required this.mealSlot,
    super.key,
  });

  final LocalDate mealDate;
  final MealSlot mealSlot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entriesAsync = ref.watch(weekMealEntriesProvider);
    final lotsAsync = ref.watch(pantryLotsProvider);
    final today = LocalDate.today();

    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Kiểm tra bữa ${mealSlot.labelVi} (${mealDate.day}/${mealDate.month})',
        ),
      ),
      body: entriesAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(child: Text('Lỗi tải thực đơn: $err')),
        data: (weekEntries) {
          return lotsAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (err, _) => Center(child: Text('Lỗi tải kho: $err')),
            data: (lots) {
              final mealEntries = weekEntries
                  .where(
                    (e) => e.mealDate == mealDate && e.mealSlot == mealSlot,
                  )
                  .toList(growable: false);
              final summary = const MealIngredientChecker().checkMeal(
                mealEntries: mealEntries,
                pantryLots: lots,
                today: today,
              );

              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  _OverallBanner(status: summary.overallStatus),
                  const SizedBox(height: 8),
                  Text(
                    'Chỉ tính cho bữa này theo kho còn hạn tại thời điểm xem (không giữ chỗ).',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (summary.items.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Text(
                      'Nguyên liệu định lượng',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    for (final item in summary.items)
                      _CheckItemCard(item: item),
                  ],
                  if (summary.uncheckableItems.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Text(
                      'Cần bổ sung định lượng chuẩn',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    for (final item in summary.uncheckableItems)
                      Card(
                        margin: const EdgeInsets.only(bottom: 6),
                        child: ListTile(
                          leading: const Icon(Icons.warning_amber_rounded),
                          title: Text(
                            '${item.displayName} (${item.recipeName})',
                          ),
                          subtitle: Text(item.reason),
                        ),
                      ),
                  ],
                  if (summary.optionalItems.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Text(
                      'Gia vị / tùy chọn (tự kiểm tra)',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    for (final item in summary.optionalItems)
                      Card(
                        margin: const EdgeInsets.only(bottom: 6),
                        child: ListTile(
                          leading: const Icon(Icons.info_outline),
                          title: Text(
                            '${item.displayName} (${item.recipeName})',
                          ),
                          subtitle: item.note != null ? Text(item.note!) : null,
                        ),
                      ),
                  ],
                  if (summary.cookedEntries.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Text(
                      'Món đã nấu trong bữa (không tính lại)',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    for (final entry in summary.cookedEntries)
                      Card(
                        margin: const EdgeInsets.only(bottom: 6),
                        child: ListTile(
                          leading: const Icon(Icons.check_circle_outline),
                          title: Text(entry.snapshot.recipeName),
                          subtitle: Text('${entry.plannedServings} khẩu phần'),
                        ),
                      ),
                  ],
                ],
              );
            },
          );
        },
      ),
    );
  }
}

class _OverallBanner extends StatelessWidget {
  const _OverallBanner({required this.status});

  final MealCheckOverallStatus status;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final (label, icon, bg, fg) = switch (status) {
      MealCheckOverallStatus.sufficient => (
        'Đủ nguyên liệu cho bữa này',
        Icons.check_circle,
        colorScheme.primaryContainer,
        colorScheme.onPrimaryContainer,
      ),
      MealCheckOverallStatus.missing => (
        'Thiếu nguyên liệu so với kho hiện tại',
        Icons.remove_circle_outline,
        colorScheme.errorContainer,
        colorScheme.onErrorContainer,
      ),
      MealCheckOverallStatus.incompleteData => (
        'Chưa đủ dữ liệu định lượng để kết luận',
        Icons.warning_amber_rounded,
        colorScheme.tertiaryContainer,
        colorScheme.onTertiaryContainer,
      ),
      MealCheckOverallStatus.empty => (
        'Không còn món chưa nấu để kiểm tra',
        Icons.info_outline,
        colorScheme.surfaceContainerHighest,
        colorScheme.onSurface,
      ),
    };

    return Card(
      color: bg,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Icon(icon, color: fg),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(color: fg, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CheckItemCard extends StatelessWidget {
  const _CheckItemCard({required this.item});

  final MealIngredientCheckItem item;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isMissing = item.status == MealIngredientCheckStatus.missing;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        title: Text(item.displayName),
        subtitle: Text(
          'Cần: ${item.requiredQuantity.formatDisplay()} · Kho còn hạn: ${item.availableQuantity.formatDisplay()}',
        ),
        trailing: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: isMissing
                ? colorScheme.errorContainer
                : colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            isMissing ? 'Thiếu ${item.missingQuantity.formatDisplay()}' : 'Đủ',
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: isMissing
                  ? colorScheme.onErrorContainer
                  : colorScheme.onPrimaryContainer,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}
