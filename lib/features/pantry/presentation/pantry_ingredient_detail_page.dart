import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/local_date.dart';
import '../domain/pantry_lot.dart';
import '../domain/pantry_summary.dart';
import 'pantry_controller.dart';
import 'widgets/pantry_lot_form_sheet.dart';

/// Detail view for a single ingredient showing total stock and all individual lots.
class PantryIngredientDetailPage extends ConsumerWidget {
  const PantryIngredientDetailPage({required this.ingredientId, super.key});

  final String ingredientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summariesAsync = ref.watch(pantrySummariesProvider);
    final warningDays = ref.watch(expiryWarningDaysProvider);
    final today = LocalDate.today();

    return summariesAsync.when(
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (err, _) => Scaffold(
        appBar: AppBar(title: const Text('Chi tiết nguyên liệu')),
        body: Center(child: Text('Lỗi tải dữ liệu: $err')),
      ),
      data: (summaries) {
        IngredientPantrySummary? match;
        for (final s in summaries) {
          if (s.ingredient.id == ingredientId) {
            match = s;
            break;
          }
        }

        if (match == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('Chi tiết nguyên liệu')),
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.inventory_2_outlined,
                      size: 48,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Chưa có lô nào cho nguyên liệu này.',
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            ),
            floatingActionButton: FloatingActionButton.extended(
              onPressed: () => PantryLotFormSheet.show(
                context,
                initialIngredientId: ingredientId,
              ),
              icon: const Icon(Icons.add),
              label: const Text('Thêm lô'),
            ),
          );
        }

        final summary = match;
        final colorScheme = Theme.of(context).colorScheme;
        final textTheme = Theme.of(context).textTheme;
        final hasExpired = summary.hasExpiredOn(today);
        final hasExpiringSoon = summary.hasExpiringSoonOn(
          today,
          warningDays: warningDays,
        );

        return Scaffold(
          appBar: AppBar(title: Text(summary.ingredient.name)),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Tổng tồn kho',
                              style: textTheme.labelLarge?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              summary.totalQuantity.formatDisplay(),
                              style: textTheme.headlineMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '${summary.lotCount} lô đang lưu · Đơn vị chuẩn: ${summary.ingredient.defaultUnit.labelVi}',
                              style: textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (hasExpired)
                        _DetailTag(
                          label: 'Có lô hết hạn',
                          backgroundColor: colorScheme.errorContainer,
                          foregroundColor: colorScheme.onErrorContainer,
                        )
                      else if (hasExpiringSoon)
                        _DetailTag(
                          label: 'Sắp hết hạn',
                          backgroundColor: colorScheme.tertiaryContainer,
                          foregroundColor: colorScheme.onTertiaryContainer,
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Text(
                    'Danh sách lô',
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '(${summary.lotCount})',
                    style: textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              for (final lot in summary.lots)
                _LotCard(
                  lot: lot,
                  today: today,
                  warningDays: warningDays,
                  onEdit: () =>
                      PantryLotFormSheet.show(context, existingLot: lot),
                  onDelete: () => _confirmRemove(context, ref, lot),
                ),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: () => PantryLotFormSheet.show(
              context,
              initialIngredientId: ingredientId,
            ),
            icon: const Icon(Icons.add),
            label: const Text('Thêm lô'),
          ),
        );
      },
    );
  }

  Future<void> _confirmRemove(
    BuildContext context,
    WidgetRef ref,
    PantryLot lot,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(lot.hasHistory ? 'Đưa lô về 0?' : 'Xóa lô nguyên liệu?'),
        content: Text(
          lot.hasHistory
              ? 'Lô này đã có lịch sử tiêu thụ nên sẽ được điều chỉnh về 0 để giữ nguyên lịch sử.'
              : 'Thao tác này sẽ xóa lô ${lot.quantity.formatDisplay()} khỏi kho.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(lot.hasHistory ? 'Đưa về 0' : 'Xóa'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    final result = await ref
        .read(pantryControllerProvider)
        .removeOrZeroLot(lot.id);
    if (!context.mounted) return;
    result.when(
      success: (_) {},
      failure: (err) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(err.message)));
      },
    );
  }
}

class _LotCard extends StatelessWidget {
  const _LotCard({
    required this.lot,
    required this.today,
    required this.warningDays,
    required this.onEdit,
    required this.onDelete,
  });

  final PantryLot lot;
  final LocalDate today;
  final int warningDays;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final status = lot.expiryStatusOn(today, warningDays: warningDays);

    final (String statusLabel, Color tagBg, Color tagFg) = switch (status) {
      PantryExpiryStatus.expired => (
        'Đã hết hạn',
        colorScheme.errorContainer,
        colorScheme.onErrorContainer,
      ),
      PantryExpiryStatus.expiringSoon => (
        today.daysUntil(lot.expiryDate!) == 0
            ? 'Hết hạn hôm nay'
            : 'Còn ${today.daysUntil(lot.expiryDate!)} ngày',
        colorScheme.tertiaryContainer,
        colorScheme.onTertiaryContainer,
      ),
      PantryExpiryStatus.usable => (
        'Còn hạn',
        colorScheme.secondaryContainer,
        colorScheme.onSecondaryContainer,
      ),
      PantryExpiryStatus.unknown => (
        'Chưa rõ hạn',
        colorScheme.surfaceContainerHigh,
        colorScheme.onSurfaceVariant,
      ),
    };

    final expiryText = lot.expiryDate == null
        ? 'Chưa có thông tin hạn dùng'
        : 'Hạn sử dụng: ${_formatDateVi(lot.expiryDate!)}';

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          lot.quantity.formatDisplay(),
                          style: textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(width: 8),
                        _DetailTag(
                          label: statusLabel,
                          backgroundColor: tagBg,
                          foregroundColor: tagFg,
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      expiryText,
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (lot.hasHistory) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Đã có lịch sử nấu ăn',
                        style: textTheme.labelSmall?.copyWith(
                          color: colorScheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Sửa lô',
                onPressed: onEdit,
                icon: const Icon(Icons.edit_outlined),
              ),
              IconButton(
                tooltip: lot.hasHistory ? 'Đưa về 0' : 'Xóa lô',
                onPressed: onDelete,
                icon: Icon(
                  Icons.delete_outline,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _formatDateVi(LocalDate date) {
    final d = date.day.toString().padLeft(2, '0');
    final m = date.month.toString().padLeft(2, '0');
    return '$d/$m/${date.year}';
  }
}

class _DetailTag extends StatelessWidget {
  const _DetailTag({
    required this.label,
    required this.backgroundColor,
    required this.foregroundColor,
  });

  final String label;
  final Color backgroundColor;
  final Color foregroundColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: foregroundColor, fontWeight: FontWeight.w700),
      ),
    );
  }
}
