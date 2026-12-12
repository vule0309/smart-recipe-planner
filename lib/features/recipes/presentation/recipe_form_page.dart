import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/quantity/exact_quantity.dart';
import '../../../core/quantity/measurement_unit.dart';
import '../../../core/widgets/searchable_picker_field.dart';
import '../../pantry/domain/ingredient.dart';
import '../../pantry/presentation/pantry_controller.dart';
import '../domain/recipe.dart';
import 'recipe_controller.dart';

/// Full-screen form for manually creating or editing a [Recipe].
class RecipeFormPage extends ConsumerStatefulWidget {
  const RecipeFormPage({this.existingRecipe, super.key});

  final Recipe? existingRecipe;

  @override
  ConsumerState<RecipeFormPage> createState() => _RecipeFormPageState();
}

class _RecipeFormPageState extends ConsumerState<RecipeFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _servingsController;
  late final TextEditingController _minutesController;

  late final List<_IngredientRowState> _ingredientRows;
  late final List<TextEditingController> _stepControllers;

  bool _isSaving = false;
  String? _errorMessage;

  bool get _isEditing => widget.existingRecipe != null;

  @override
  void initState() {
    super.initState();
    final recipe = widget.existingRecipe;
    _nameController = TextEditingController(text: recipe?.name ?? '');
    _servingsController = TextEditingController(
      text: (recipe?.baseServings ?? 2).toString(),
    );
    _minutesController = TextEditingController(
      text: recipe?.estimatedMinutes?.toString() ?? '',
    );

    if (recipe != null && recipe.ingredients.isNotEmpty) {
      _ingredientRows = recipe.ingredients
          .map(_IngredientRowState.fromExisting)
          .toList();
    } else {
      _ingredientRows = [_IngredientRowState.empty()];
    }

    if (recipe != null && recipe.steps.isNotEmpty) {
      _stepControllers = recipe.steps
          .map((s) => TextEditingController(text: s.instruction))
          .toList();
    } else {
      _stepControllers = [TextEditingController()];
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _servingsController.dispose();
    _minutesController.dispose();
    for (final row in _ingredientRows) {
      row.dispose();
    }
    for (final c in _stepControllers) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ingredientsAsync = ref.watch(pantryIngredientsProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(_isEditing ? 'Chỉnh sửa món ăn' : 'Thêm món ăn mới'),
      ),
      body: ingredientsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('Không tải được danh mục nguyên liệu: $err'),
          ),
        ),
        data: (catalog) {
          return Form(
            key: _formKey,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Thông tin món ăn',
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _nameController,
                            decoration: const InputDecoration(
                              labelText: 'Tên món ăn',
                              hintText: 'Ví dụ: Trứng xào cà chua',
                            ),
                            validator: (v) => (v == null || v.trim().isEmpty)
                                ? 'Nhập tên món ăn'
                                : null,
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: TextFormField(
                                  controller: _servingsController,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: 'Số khẩu phần gốc',
                                  ),
                                  validator: (v) {
                                    final n = int.tryParse(v?.trim() ?? '');
                                    if (n == null || n <= 0) {
                                      return 'Phải >= 1';
                                    }
                                    return null;
                                  },
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: TextFormField(
                                  controller: _minutesController,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: 'Thời gian (phút)',
                                    hintText: 'Tùy chọn',
                                  ),
                                  validator: (v) {
                                    final trimmed = v?.trim() ?? '';
                                    if (trimmed.isEmpty) return null;
                                    final n = int.tryParse(trimmed);
                                    if (n == null || n <= 0) {
                                      return 'Phải > 0';
                                    }
                                    return null;
                                  },
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Nguyên liệu (${_ingredientRows.length})',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      TextButton.icon(
                        onPressed: () {
                          setState(() {
                            _ingredientRows.add(_IngredientRowState.empty());
                          });
                        },
                        icon: const Icon(Icons.add),
                        label: const Text('Thêm nguyên liệu'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  for (var i = 0; i < _ingredientRows.length; i++)
                    _buildIngredientCard(i, catalog),
                  const SizedBox(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Các bước chế biến (${_stepControllers.length})',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      TextButton.icon(
                        onPressed: () {
                          setState(() {
                            _stepControllers.add(TextEditingController());
                          });
                        },
                        icon: const Icon(Icons.add),
                        label: const Text('Thêm bước'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  for (var i = 0; i < _stepControllers.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            margin: const EdgeInsets.only(top: 12),
                            width: 26,
                            height: 26,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: Theme.of(context)
                                  .colorScheme
                                  .primaryContainer,
                              shape: BoxShape.circle,
                            ),
                            child: Text(
                              '${i + 1}',
                              style: Theme.of(context).textTheme.labelMedium
                                  ?.copyWith(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onPrimaryContainer,
                                    fontWeight: FontWeight.w700,
                                  ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextFormField(
                              controller: _stepControllers[i],
                              maxLines: null,
                              decoration: InputDecoration(
                                labelText: 'Bước ${i + 1}',
                              ),
                            ),
                          ),
                          if (_stepControllers.length > 1)
                            IconButton(
                              tooltip: 'Xóa bước',
                              onPressed: () {
                                setState(() {
                                  final removed = _stepControllers.removeAt(i);
                                  removed.dispose();
                                });
                              },
                              icon: const Icon(Icons.delete_outline),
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
                ],
              ),
            ),
          );
        },
      ),
      bottomNavigationBar: ingredientsAsync.whenOrNull(
        data: (catalog) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: FilledButton(
              onPressed: _isSaving ? null : () => _submit(catalog),
              child: _isSaving
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(_isEditing ? 'Lưu thay đổi' : 'Lưu món ăn'),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildIngredientCard(int index, List<Ingredient> catalog) {
    final row = _ingredientRows[index];
    final selectedCatalog = _findCatalogItem(catalog, row.ingredientId);
    final isCatalogMode = !row.isCustomOptional && selectedCatalog != null;
    final compatibleUnits = isCatalogMode
        ? MeasurementUnit.values
              .where((u) => u.isCompatibleWith(selectedCatalog.defaultUnit))
              .toList(growable: false)
        : MeasurementUnit.values;
    final activeUnit = (row.unit != null && compatibleUnits.contains(row.unit))
        ? row.unit!
        : (selectedCatalog?.defaultUnit ?? MeasurementUnit.gram);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: SearchablePickerField<String?>(
                      labelText: 'Chọn nguyên liệu',
                      sheetTitle: 'Chọn nguyên liệu',
                      selectedValue: row.isCustomOptional
                          ? null
                          : (selectedCatalog?.id),
                      options: [
                        for (final item in catalog)
                          PickerOption<String?>(
                            value: item.id,
                            label: item.name,
                            subtitle:
                                'Đơn vị mặc định: ${item.defaultUnit.labelVi}',
                          ),
                        const PickerOption<String?>(
                          value: null,
                          label: 'Gia vị / tùy chọn khác',
                          subtitle: 'Nhập tên tự do, không trừ kho chuẩn',
                        ),
                      ],
                      onChanged: (value) {
                        setState(() {
                          if (value == null) {
                            row.isCustomOptional = true;
                            row.isOptional = true;
                            row.ingredientId = null;
                          } else {
                            final picked = catalog.firstWhere(
                              (e) => e.id == value,
                            );
                            row.isCustomOptional = false;
                            row.ingredientId = picked.id;
                            row.unit = picked.defaultUnit;
                            row.customNameController.text = picked.name;
                          }
                        });
                      },
                    ),
                  ),
                  if (_ingredientRows.length > 1)
                    IconButton(
                      tooltip: 'Xóa nguyên liệu',
                      onPressed: () {
                        setState(() {
                          final removed = _ingredientRows.removeAt(index);
                          removed.dispose();
                        });
                      },
                      icon: const Icon(Icons.delete_outline),
                    ),
                ],
              ),
              if (row.isCustomOptional) ...[
                const SizedBox(height: 10),
                TextFormField(
                  controller: row.customNameController,
                  decoration: const InputDecoration(
                    labelText: 'Tên nguyên liệu / gia vị',
                    hintText: 'Ví dụ: Muối tiêu',
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextFormField(
                      controller: row.qtyController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: row.isCustomOptional
                            ? 'Số lượng (tùy chọn)'
                            : 'Số lượng',
                      ),
                      validator: (value) {
                        final trimmed = value?.trim() ?? '';
                        if (trimmed.isEmpty) {
                          return row.isCustomOptional ? null : 'Nhập số lượng';
                        }
                        final parsed = double.tryParse(
                          trimmed.replaceAll(',', '.'),
                        );
                        if (parsed == null || parsed.isNaN || parsed <= 0) {
                          return 'Phải > 0';
                        }
                        return null;
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: DropdownButtonFormField<MeasurementUnit>(
                      initialValue: activeUnit,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Đơn vị'),
                      items: compatibleUnits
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
                      onChanged: (v) {
                        if (v != null) setState(() => row.unit = v);
                      },
                    ),
                  ),
                ],
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: row.isOptional,
                title: const Text('Nguyên liệu tùy chọn'),
                onChanged: (v) {
                  setState(() => row.isOptional = v ?? false);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Ingredient? _findCatalogItem(List<Ingredient> catalog, String? id) {
    if (catalog.isEmpty) return null;
    if (id != null) {
      for (final item in catalog) {
        if (item.id == id) return item;
      }
    }
    return catalog.first;
  }

  Future<void> _submit(List<Ingredient> catalog) async {
    if (!_formKey.currentState!.validate()) return;

    final steps = _stepControllers
        .map((c) => c.text.trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    if (steps.isEmpty) {
      setState(
        () => _errorMessage = 'Vui lòng nhập ít nhất một bước chế biến.',
      );
      return;
    }

    final ingredientDrafts = <RecipeIngredientDraft>[];
    for (final row in _ingredientRows) {
      final selectedCatalog = _findCatalogItem(catalog, row.ingredientId);
      final isCustom = row.isCustomOptional || selectedCatalog == null;
      final displayName = isCustom
          ? row.customNameController.text.trim()
          : selectedCatalog.name;

      final qtyText = row.qtyController.text.trim();
      final unit =
          row.unit ?? selectedCatalog?.defaultUnit ?? MeasurementUnit.gram;
      final quantity = qtyText.isEmpty
          ? null
          : ExactQuantity.parse(qtyText, unit);

      ingredientDrafts.add(
        RecipeIngredientDraft(
          ingredientId: isCustom ? null : selectedCatalog.id,
          displayName: displayName,
          quantity: quantity,
          isOptional: row.isOptional,
        ),
      );
    }

    final minutesText = _minutesController.text.trim();
    final draft = RecipeDraft(
      name: _nameController.text.trim(),
      baseServings: int.parse(_servingsController.text.trim()),
      estimatedMinutes: minutesText.isEmpty ? null : int.parse(minutesText),
      isFavorite: widget.existingRecipe?.isFavorite ?? false,
      source: widget.existingRecipe?.source ?? RecipeSource.manual,
      ingredients: ingredientDrafts,
      steps: steps,
    );

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    final controller = ref.read(recipeControllerProvider);
    final result = _isEditing
        ? await controller.updateRecipe(widget.existingRecipe!.id, draft)
        : await controller.createRecipe(draft);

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

class _IngredientRowState {
  _IngredientRowState({
    required this.ingredientId,
    required this.isCustomOptional,
    required this.isOptional,
    required this.unit,
    required this.qtyController,
    required this.customNameController,
  });

  factory _IngredientRowState.empty() {
    return _IngredientRowState(
      ingredientId: null,
      isCustomOptional: false,
      isOptional: false,
      unit: null,
      qtyController: TextEditingController(),
      customNameController: TextEditingController(),
    );
  }

  factory _IngredientRowState.fromExisting(RecipeIngredient item) {
    final qtyText = item.quantity == null
        ? ''
        : item.quantity!
              .toDouble()
              .toStringAsFixed(3)
              .replaceFirst(RegExp(r'\.?0+$'), '');
    return _IngredientRowState(
      ingredientId: item.ingredientId,
      isCustomOptional: item.ingredientId == null,
      isOptional: item.isOptional,
      unit: item.unit,
      qtyController: TextEditingController(text: qtyText),
      customNameController: TextEditingController(text: item.displayName),
    );
  }

  String? ingredientId;
  bool isCustomOptional;
  bool isOptional;
  MeasurementUnit? unit;
  final TextEditingController qtyController;
  final TextEditingController customNameController;

  void dispose() {
    qtyController.dispose();
    customNameController.dispose();
  }
}
