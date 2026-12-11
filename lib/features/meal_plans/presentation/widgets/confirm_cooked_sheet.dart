import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/quantity/exact_quantity.dart';
import '../../../../core/quantity/measurement_unit.dart';
import '../../domain/cooking_event.dart';
import '../../domain/meal_entry.dart';
import '../meal_plan_controller.dart';

/// Bottom sheet allowing the user to review/adjust actual ingredient quantities
/// before confirming a [MealEntry] as cooked and deducting pantry stock.
class ConfirmCookedSheet extends ConsumerStatefulWidget {
  const ConfirmCookedSheet({required this.entry, super.key});

  final MealEntry entry;

  static Future<bool?> show(BuildContext context, MealEntry entry) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => ConfirmCookedSheet(entry: entry),
    );
  }

  @override
  ConsumerState<ConfirmCookedSheet> createState() => _ConfirmCookedSheetState();
}

class _ConfirmCookedSheetState extends ConsumerState<ConfirmCookedSheet> {
  final _formKey = GlobalKey<FormState>();
  late final List<_UsageFieldState> _usageFields;
  bool _isSaving = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    final snapshot = widget.entry.snapshot;
    _usageFields = [];
    for (final item in snapshot.ingredients) {
      if (!item.isQuantifiedAndStandardized) continue;
      final scaled = item.baseQuantity!.scaleByServings(
        baseServings: snapshot.baseServings,
        targetServings: widget.entry.plannedServings,
      );
      _usageFields.add(
        _UsageFieldState(
          ingredientId: item.ingredientId!,
          displayName: item.displayName,
          unit: scaled.unit,
          controller: TextEditingController(
            text: scaled
                .toDouble()
                .toStringAsFixed(3)
                .replaceFirst(RegExp(r'\.?0+$'), ''),
          ),
        ),
      );
    }
  }

  @override
  void dispose() {
    for (final field in _usageFields) {
      field.controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final nonQuantified = widget.entry.snapshot.ingredients
        .where((i) => !i.isQuantifiedAndStandardized)
        .toList(growable: false);

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + bottomInset),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Xác nhận đã nấu: ${widget.entry.snapshot.recipeName}',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 6),
              Text(
                'Kiểm tra hoặc điều chỉnh lượng thực tế đã dùng để trừ kho.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              if (_usageFields.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'Món này không có nguyên liệu định lượng để trừ kho.',
                  ),
                )
              else
                for (final field in _usageFields)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: TextFormField(
                            controller: field.controller,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: InputDecoration(
                              labelText: field.displayName,
                              border: const OutlineInputBorder(),
                            ),
                            validator: (v) {
                              final trimmed = v?.trim() ?? '';
                              if (trimmed.isEmpty) return 'Nhập số lượng';
                              final parsed = double.tryParse(
                                trimmed.replaceAll(',', '.'),
                              );
                              if (parsed == null ||
                                  parsed.isNaN ||
                                  parsed < 0) {
                                return 'Không được âm';
                              }
                              return null;
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: DropdownButtonFormField<MeasurementUnit>(
                            initialValue: field.unit,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Đơn vị',
                              border: OutlineInputBorder(),
                            ),
                            items: MeasurementUnit.values
                                .where((u) => u.isCompatibleWith(field.unit))
                                .map(
                                  (u) => DropdownMenuItem(
                                    value: u,
                                    child: Text(
                                      u.labelVi,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                )
                                .toList(growable: false),
                            onChanged: (u) {
                              if (u != null) setState(() => field.unit = u);
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
              if (nonQuantified.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  'Không tự trừ kho: ${nonQuantified.map((e) => e.displayName).join(', ')}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              if (_errorMessage != null) ...[
                const SizedBox(height: 10),
                Text(
                  _errorMessage!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _isSaving ? null : _submit,
                child: _isSaving
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Xác nhận đã nấu'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    final usages = _usageFields
        .map(
          (f) => ActualIngredientUsage(
            ingredientId: f.ingredientId,
            displayName: f.displayName,
            quantity: ExactQuantity.parse(f.controller.text, f.unit),
          ),
        )
        .toList(growable: false);

    final result = await ref
        .read(mealPlanControllerProvider)
        .confirmCooked(entryId: widget.entry.id, actualUsages: usages);

    if (!mounted) return;
    result.when(
      success: (_) => Navigator.of(context).pop(true),
      failure: (err) {
        setState(() {
          _isSaving = false;
          _errorMessage = err.message;
        });
      },
    );
  }
}

class _UsageFieldState {
  _UsageFieldState({
    required this.ingredientId,
    required this.displayName,
    required this.unit,
    required this.controller,
  });

  final String ingredientId;
  final String displayName;
  MeasurementUnit unit;
  final TextEditingController controller;
}
