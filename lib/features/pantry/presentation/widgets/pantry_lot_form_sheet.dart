import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/quantity/exact_quantity.dart';
import '../../../../core/quantity/measurement_unit.dart';
import '../../../../core/time/local_date.dart';
import '../../../../core/widgets/searchable_picker_field.dart';
import '../../domain/ingredient.dart';
import '../../domain/pantry_lot.dart';
import '../pantry_controller.dart';

/// Bottom sheet form for adding a new [PantryLot] or editing an existing one.
class PantryLotFormSheet extends ConsumerStatefulWidget {
  const PantryLotFormSheet({
    this.initialIngredientId,
    this.existingLot,
    super.key,
  });

  final String? initialIngredientId;
  final PantryLot? existingLot;

  static Future<bool?> show(
    BuildContext context, {
    String? initialIngredientId,
    PantryLot? existingLot,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => PantryLotFormSheet(
        initialIngredientId: initialIngredientId,
        existingLot: existingLot,
      ),
    );
  }

  @override
  ConsumerState<PantryLotFormSheet> createState() => _PantryLotFormSheetState();
}

class _PantryLotFormSheetState extends ConsumerState<PantryLotFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _qtyController;

  String? _selectedIngredientId;
  MeasurementUnit? _selectedUnit;
  LocalDate? _expiryDate;
  bool _isSaving = false;
  String? _errorMessage;

  bool get _isEditing => widget.existingLot != null;

  @override
  void initState() {
    super.initState();
    final lot = widget.existingLot;
    _selectedIngredientId = lot?.ingredientId ?? widget.initialIngredientId;
    _selectedUnit = lot?.unit;
    _expiryDate = lot?.expiryDate;
    _qtyController = TextEditingController(
      text: lot == null ? '' : _formatInitialQty(lot.quantity),
    );
  }

  String _formatInitialQty(ExactQuantity q) {
    final text = q.toDouble().toStringAsFixed(3);
    return text.replaceFirst(RegExp(r'\.?0+$'), '');
  }

  @override
  void dispose() {
    _qtyController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ingredientsAsync = ref.watch(pantryIngredientsProvider);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + bottomInset),
      child: ingredientsAsync.when(
        loading: () => const SizedBox(
          height: 160,
          child: Center(child: CircularProgressIndicator()),
        ),
        error: (err, _) => Padding(
          padding: const EdgeInsets.all(16),
          child: Text('Không tải được danh mục nguyên liệu: $err'),
        ),
        data: (ingredients) {
          if (ingredients.isEmpty) {
            return const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Chưa có nguyên liệu nào trong danh mục.'),
            );
          }

          final selectedIngredient = _resolveSelectedIngredient(ingredients);
          final compatibleUnits = MeasurementUnit.values
              .where((u) => u.isCompatibleWith(selectedIngredient.defaultUnit))
              .toList(growable: false);
          final activeUnit =
              (_selectedUnit != null && compatibleUnits.contains(_selectedUnit))
              ? _selectedUnit!
              : selectedIngredient.defaultUnit;

          return SingleChildScrollView(
            child: Form(
              key: _formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _isEditing
                        ? 'Cập nhật lô nguyên liệu'
                        : 'Thêm lô nguyên liệu',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 16),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: SearchablePickerField<String>(
                          labelText: 'Nguyên liệu',
                          sheetTitle: 'Chọn nguyên liệu',
                          selectedValue: selectedIngredient.id,
                          enabled: !_isEditing,
                          options: ingredients
                              .map(
                                (item) => PickerOption<String>(
                                  value: item.id,
                                  label: item.name,
                                  subtitle:
                                      'Đơn vị mặc định: ${item.defaultUnit.labelVi}',
                                ),
                              )
                              .toList(growable: false),
                          onChanged: (value) {
                            final next = ingredients.firstWhere(
                              (e) => e.id == value,
                            );
                            setState(() {
                              _selectedIngredientId = next.id;
                              _selectedUnit = next.defaultUnit;
                            });
                          },
                        ),
                      ),
                      if (!_isEditing) ...[
                        const SizedBox(width: 8),
                        IconButton.filledTonal(
                          tooltip: 'Tạo nguyên liệu mới',
                          onPressed: _isSaving ? null : _createCustomIngredient,
                          icon: const Icon(Icons.add),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextFormField(
                          controller: _qtyController,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Số lượng',
                            border: OutlineInputBorder(),
                          ),
                          validator: (value) {
                            if (value == null || value.trim().isEmpty) {
                              return 'Nhập số lượng';
                            }
                            final normalized = value.trim().replaceAll(
                              ',',
                              '.',
                            );
                            final parsed = double.tryParse(normalized);
                            if (parsed == null ||
                                parsed.isNaN ||
                                parsed.isInfinite) {
                              return 'Số không hợp lệ';
                            }
                            if (parsed < 0) {
                              return 'Không được âm';
                            }
                            if (!_isEditing && parsed == 0) {
                              return 'Phải lớn hơn 0';
                            }
                            return null;
                          },
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 2,
                        child: DropdownButtonFormField<MeasurementUnit>(
                          initialValue: activeUnit,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Đơn vị',
                            border: OutlineInputBorder(),
                          ),
                          items: compatibleUnits
                              .map(
                                (u) => DropdownMenuItem<MeasurementUnit>(
                                  value: u,
                                  child: Text(
                                    u.labelVi,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                              .toList(growable: false),
                          onChanged: (value) {
                            if (value != null) {
                              setState(() => _selectedUnit = value);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerLow
                          .withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: Theme.of(context).colorScheme.outlineVariant
                            .withValues(alpha: 0.6),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.event_outlined, size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Hạn sử dụng',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    _expiryDate == null
                                        ? 'Chưa có thông tin hạn dùng'
                                        : _formatDateVi(_expiryDate!),
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .onSurfaceVariant,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                            if (_expiryDate != null)
                              IconButton(
                                tooltip: 'Xóa hạn sử dụng',
                                onPressed: () =>
                                    setState(() => _expiryDate = null),
                                icon: const Icon(Icons.clear, size: 20),
                              ),
                            TextButton(
                              onPressed: _pickExpiryDate,
                              child: const Text('Chọn ngày'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            for (final days in [3, 7, 14, 30])
                              ActionChip(
                                label: Text(
                                  days == 30 ? '+1 tháng' : '+$days ngày',
                                ),
                                onPressed: () {
                                  final target = DateTime.now().add(
                                    Duration(days: days),
                                  );
                                  setState(
                                    () => _expiryDate = LocalDate.fromDateTime(
                                      target,
                                    ),
                                  );
                                },
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (_errorMessage != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _errorMessage!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _isSaving
                        ? null
                        : () => _submit(selectedIngredient.id, activeUnit),
                    child: _isSaving
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(_isEditing ? 'Lưu thay đổi' : 'Thêm vào kho'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Ingredient _resolveSelectedIngredient(List<Ingredient> ingredients) {
    if (_selectedIngredientId != null) {
      for (final item in ingredients) {
        if (item.id == _selectedIngredientId) return item;
      }
    }
    return ingredients.first;
  }

  Future<void> _pickExpiryDate() async {
    final now = DateTime.now();
    final initial = _expiryDate == null
        ? now
        : DateTime(_expiryDate!.year, _expiryDate!.month, _expiryDate!.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 10),
    );
    if (picked != null && mounted) {
      setState(() => _expiryDate = LocalDate.fromDateTime(picked));
    }
  }

  Future<void> _createCustomIngredient() async {
    var name = '';
    var unit = MeasurementUnit.gram;

    final created = await showDialog<Ingredient>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Nguyên liệu mới'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    onChanged: (value) => name = value,
                    autofocus: true,
                    decoration: const InputDecoration(
                      labelText: 'Tên nguyên liệu',
                      hintText: 'Ví dụ: Nấm hương',
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<MeasurementUnit>(
                    initialValue: unit,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Đơn vị chuẩn',
                    ),
                    items: MeasurementUnit.values
                        .map(
                          (u) => DropdownMenuItem(
                            value: u,
                            child: Text(
                              '${u.labelVi} (${u.group.labelVi})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(growable: false),
                    onChanged: (v) {
                      if (v != null) setDialogState(() => unit = v);
                    },
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Hủy'),
                ),
                FilledButton(
                  onPressed: () async {
                    final result = await ref
                        .read(pantryControllerProvider)
                        .createIngredient(name: name, defaultUnit: unit);
                    if (!dialogContext.mounted) return;
                    result.when(
                      success: (ingredient) =>
                          Navigator.pop(dialogContext, ingredient),
                      failure: (err) {
                        ScaffoldMessenger.of(dialogContext)
                            .showSnackBar(SnackBar(content: Text(err.message)));
                      },
                    );
                  },
                  child: const Text('Tạo'),
                ),
              ],
            );
          },
        );
      },
    );

    if (created != null && mounted) {
      setState(() {
        _selectedIngredientId = created.id;
        _selectedUnit = created.defaultUnit;
      });
    }
  }

  Future<void> _submit(String ingredientId, MeasurementUnit unit) async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    final qty = ExactQuantity.parse(_qtyController.text, unit);
    final controller = ref.read(pantryControllerProvider);
    final result = _isEditing
        ? await controller.updateLot(
            lotId: widget.existingLot!.id,
            quantity: qty,
            expiryDate: _expiryDate,
          )
        : await controller.addLot(
            ingredientId: ingredientId,
            quantity: qty,
            expiryDate: _expiryDate,
          );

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

  String _formatDateVi(LocalDate date) {
    final d = date.day.toString().padLeft(2, '0');
    final m = date.month.toString().padLeft(2, '0');
    return '$d/$m/${date.year}';
  }
}
