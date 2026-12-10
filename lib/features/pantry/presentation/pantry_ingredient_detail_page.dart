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
            body: const Center(
              child: Text('Chưa có lô nào cho nguyên liệu này.'),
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
        return Scaffold(
          appBar: AppBar(title: Text(summary.ingredient.name)),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Tổng tồn kho',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        summary.totalQuantity.formatDisplay(),
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 4),
                      Text('${summary.lotCount} lô đang lưu'),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Danh sách lô',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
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
    final status = lot.expiryStatusOn(today, warningDays: warningDays);
    final statusLabel = switch (status) {
      PantryExpiryStatus.expired => 'Đã hết hạn',
      PantryExpiryStatus.expiringSoon =>
        today.daysUntil(lot.expiryDate!) == 0
            ? 'Hết hạn hôm nay (còn dùng được)'
            : 'Sắp hết hạn (còn ${today.daysUntil(lot.expiryDate!)} ngày)',
      PantryExpiryStatus.usable => 'Còn hạn',
      PantryExpiryStatus.unknown => 'Chưa có thông tin hạn dùng',
    };
    final expiryText = lot.expiryDate == null
        ? statusLabel
        : 'Hạn: ${_formatDateVi(lot.expiryDate!)} · $statusLabel';

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        title: Text(lot.quantity.formatDisplay()),
        subtitle: Text(
          lot.hasHistory ? '$expiryText · Đã có lịch sử' : expiryText,
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Sửa lô',
              onPressed: onEdit,
              icon: const Icon(Icons.edit_outlined),
            ),
            IconButton(
              tooltip: lot.hasHistory ? 'Đưa về 0' : 'Xóa lô',
              onPressed: onDelete,
              icon: const Icon(Icons.delete_outline),
            ),
          ],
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
