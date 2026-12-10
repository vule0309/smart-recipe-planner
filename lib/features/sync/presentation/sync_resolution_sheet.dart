import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/quantity/exact_quantity.dart';
import '../../meal_plans/domain/cooking_event.dart';
import '../data/drift_sync_reconciliation_repository.dart';
import '../domain/sync_conflict.dart';
import 'sync_controller.dart';

/// Bottom sheet allowing the user to inspect a server-rejected cooking operation,
/// compare requested vs current stock, and either cancel or adjust & resubmit.
class SyncResolutionSheet extends ConsumerStatefulWidget {
  const SyncResolutionSheet({super.key, required this.conflict});

  final SyncConflictItem conflict;

  static Future<void> show(BuildContext context, SyncConflictItem conflict) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => SyncResolutionSheet(conflict: conflict),
    );
  }

  static Future<void> showForMealEntry(
    BuildContext context,
    WidgetRef ref,
    String mealEntryId,
  ) async {
    final conflicts = await ref
        .read(syncReconciliationRepositoryProvider)
        .listConflicts();
    if (!context.mounted) return;
    final match = conflicts.where((c) => c.mealEntryId == mealEntryId).toList();
    if (match.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Không tìm thấy thao tác xung đột cho món này.'),
        ),
      );
      return;
    }
    await show(context, match.first);
  }

  @override
  ConsumerState<SyncResolutionSheet> createState() =>
      _SyncResolutionSheetState();
}

class _SyncResolutionSheetState extends ConsumerState<SyncResolutionSheet> {
  final _formKey = GlobalKey<FormState>();
  late final Map<String, TextEditingController> _controllers;
  bool _isSubmitting = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _controllers = {
      for (final item in widget.conflict.ingredients)
        item.ingredientId: TextEditingController(
          text: item.requestedQuantity.toDouble().toString().replaceFirst(
            RegExp(r'\.0+$'),
            '',
          ),
        ),
    };
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final conflict = widget.conflict;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + bottomInset),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.sync_problem_outlined, color: colors.error),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Xử lý đồng bộ: ${conflict.dishName}',
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colors.errorContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      conflict.reasonMessage,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.onErrorContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (conflict.hasDependentOperations) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Có thao tác hoàn tác phụ thuộc đang tạm chặn và sẽ được dọn sạch khi xử lý.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onErrorContainer,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Đối chiếu nguyên liệu (Yêu cầu / Hiện có)',
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              for (final item in conflict.ingredients) ...[
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                item.displayName,
                                style: theme.textTheme.titleSmall,
                              ),
                            ),
                            Chip(
                              label: Text(item.isSufficient ? 'Đủ' : 'Thiếu'),
                              backgroundColor: item.isSufficient
                                  ? colors.primaryContainer
                                  : colors.errorContainer,
                              labelStyle: TextStyle(
                                color: item.isSufficient
                                    ? colors.onPrimaryContainer
                                    : colors.onErrorContainer,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Đã khai: ${item.requestedQuantity.formatDisplay()}  •  Hiện có: ${item.availableQuantity.formatDisplay()}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextFormField(
                          controller: _controllers[item.ingredientId],
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: InputDecoration(
                            labelText:
                                'Lượng gửi lại (${item.requestedQuantity.unit.labelVi})',
                            border: const OutlineInputBorder(),
                            isDense: true,
                          ),
                          validator: (value) {
                            try {
                              final parsed = ExactQuantity.parse(
                                value ?? '',
                                item.requestedQuantity.unit,
                              );
                              if (parsed.millis <= 0) {
                                return 'Nhập số lớn hơn 0';
                              }
                              return null;
                            } catch (_) {
                              return 'Nhập số lớn hơn 0';
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              if (_errorText != null) ...[
                const SizedBox(height: 8),
                Text(
                  _errorText!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.error,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _isSubmitting ? null : _cancelRejected,
                      child: const Text('Hủy ghi nhận'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: _isSubmitting ? null : _resubmit,
                      child: _isSubmitting
                          ? const SizedBox(
                              height: 18,
                              width: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('Gửi lại thao tác mới'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _cancelRejected() async {
    setState(() {
      _isSubmitting = true;
      _errorText = null;
    });
    try {
      await ref
          .read(syncReconciliationRepositoryProvider)
          .cancelRejectedCooking(widget.conflict.rejectedOperation.operationId);
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Đã hủy ghi nhận bị từ chối.')),
      );
    } on AppFailure catch (e) {
      setState(() => _errorText = e.message);
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  Future<void> _resubmit() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    final adjustedUsages = <ActualIngredientUsage>[];
    for (final item in widget.conflict.ingredients) {
      final raw = _controllers[item.ingredientId]!.text;
      final qty = ExactQuantity.parse(raw, item.requestedQuantity.unit);
      adjustedUsages.add(
        ActualIngredientUsage(
          ingredientId: item.ingredientId,
          displayName: item.displayName,
          quantity: qty,
        ),
      );
    }

    setState(() {
      _isSubmitting = true;
      _errorText = null;
    });
    try {
      await ref
          .read(syncReconciliationRepositoryProvider)
          .resubmitRejectedCooking(
            rejectedOperationId: widget.conflict.rejectedOperation.operationId,
            adjustedUsages: adjustedUsages,
          );
      await ref.read(syncControllerProvider.notifier).syncNow();
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Đã tạo ghi nhận mới để đồng bộ.')),
      );
    } on AppFailure catch (e) {
      setState(() => _errorText = e.message);
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }
}
