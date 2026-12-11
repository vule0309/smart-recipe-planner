import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/quantity/exact_quantity.dart';
import '../../../core/quantity/measurement_unit.dart';
import '../../../core/widgets/searchable_picker_field.dart';
import '../../pantry/domain/ingredient.dart';
import '../../pantry/domain/pantry_summary.dart';
import '../../pantry/presentation/pantry_controller.dart';
import '../../recipes/presentation/recipe_detail_page.dart';
import '../domain/ai_dish_pantry_reconciler.dart';
import '../domain/ai_suggestion_contract.dart';
import 'ai_suggestions_controller.dart';

/// Main screen for configuring AI recipe requests and viewing streamed results.
class AiSuggestionsPage extends ConsumerStatefulWidget {
  const AiSuggestionsPage({super.key});

  @override
  ConsumerState<AiSuggestionsPage> createState() => _AiSuggestionsPageState();
}

class _AiSuggestionsPageState extends ConsumerState<AiSuggestionsPage> {
  static const List<int> _quickMinutes = [15, 20, 30, 45, 60];
  static const List<String> _quickPreferences = [
    'Món chay',
    'Ít dầu mỡ',
    'Nhanh gọn',
    'Thanh đạm',
  ];
  static const List<String> _quickExclusions = [
    'thịt',
    'cá',
    'hải sản',
    'đậu phộng',
    'cay',
  ];

  final Set<String> _selectedIngredientIds = <String>{};
  int _servings = 2;
  int _maxMinutes = 20;

  late final TextEditingController _minutesController;
  late final TextEditingController _dietaryController;
  late final TextEditingController _excludedInputController;
  late final TextEditingController _noteController;

  final List<String> _excludedItems = <String>[];

  @override
  void initState() {
    super.initState();
    _minutesController = TextEditingController(text: '$_maxMinutes');
    _dietaryController = TextEditingController();
    _excludedInputController = TextEditingController();
    _noteController = TextEditingController();
  }

  @override
  void dispose() {
    _minutesController.dispose();
    _dietaryController.dispose();
    _excludedInputController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  void _addExclusionFromInput() {
    final raw = _excludedInputController.text;
    if (raw.trim().isEmpty) return;
    final parts = raw.split(',');
    setState(() {
      for (final part in parts) {
        _addExclusionValue(part);
      }
      _excludedInputController.clear();
    });
  }

  void _addExclusionValue(String raw) {
    final normalized = raw.trim();
    if (normalized.isEmpty) return;
    final exists = _excludedItems.any(
      (item) => item.toLowerCase() == normalized.toLowerCase(),
    );
    if (!exists) {
      _excludedItems.add(normalized);
    }
  }

  void _submit(List<IngredientPantrySummary> availableSummaries) {
    if (_excludedInputController.text.trim().isNotEmpty) {
      _addExclusionFromInput();
    }

    final parsedMinutes = int.tryParse(_minutesController.text.trim());
    final effectiveMinutes = parsedMinutes ?? _maxMinutes;

    final selectedItems = availableSummaries
        .where((s) => _selectedIngredientIds.contains(s.ingredient.id))
        .map(
          (s) => AiPantryItemInput(
            ingredientId: s.ingredient.id,
            name: s.ingredient.name,
            quantity: s.totalQuantity,
          ),
        )
        .toList(growable: false);

    final request = AiSuggestionRequest(
      availableIngredients: selectedItems,
      servings: _servings,
      maxMinutes: effectiveMinutes,
      dietaryPreference: _dietaryController.text.trim().isEmpty
          ? null
          : _dietaryController.text.trim(),
      excludedIngredients: List<String>.unmodifiable(_excludedItems),
      note: _noteController.text.trim().isEmpty
          ? null
          : _noteController.text.trim(),
    );

    ref
        .read(aiSuggestionsControllerProvider.notifier)
        .generateSuggestion(request);
  }

  @override
  Widget build(BuildContext context) {
    final summariesAsync = ref.watch(pantrySummariesProvider);
    final aiState = ref.watch(aiSuggestionsControllerProvider);
    final availableSummaries =
        (summariesAsync.value ?? const <IngredientPantrySummary>[])
            .where((s) => s.totalQuantity.millis > 0)
            .toList(growable: false);

    return Scaffold(
      appBar: AppBar(
        title: const Text('AI gợi ý món ăn'),
        actions: [
          if (aiState.status != AiSuggestionStatus.idle && !aiState.isBusy)
            IconButton(
              tooltip: 'Xóa kết quả',
              onPressed: () {
                ref.read(aiSuggestionsControllerProvider.notifier).reset();
              },
              icon: const Icon(Icons.refresh),
            ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _PantrySelectionCard(
              summariesAsync: summariesAsync,
              availableSummaries: availableSummaries,
              selectedIds: _selectedIngredientIds,
              enabled: !aiState.isBusy,
              onToggle: (id) {
                setState(() {
                  if (!_selectedIngredientIds.remove(id)) {
                    _selectedIngredientIds.add(id);
                  }
                });
              },
              onSelectAll: () {
                setState(() {
                  _selectedIngredientIds
                    ..clear()
                    ..addAll(availableSummaries.map((s) => s.ingredient.id));
                });
              },
              onClearAll: () {
                setState(() {
                  _selectedIngredientIds.clear();
                });
              },
            ),
            const SizedBox(height: 12),
            _RequestOptionsCard(
              servings: _servings,
              maxMinutes: _maxMinutes,
              quickMinutes: _quickMinutes,
              quickPreferences: _quickPreferences,
              quickExclusions: _quickExclusions,
              minutesController: _minutesController,
              dietaryController: _dietaryController,
              excludedInputController: _excludedInputController,
              noteController: _noteController,
              excludedItems: _excludedItems,
              enabled: !aiState.isBusy,
              onServingsChanged: (value) => setState(() => _servings = value),
              onMinutesSelected: (minutes) {
                setState(() {
                  _maxMinutes = minutes;
                  _minutesController.text = '$minutes';
                });
              },
              onPreferenceTap: (pref) {
                setState(() {
                  if (_dietaryController.text.trim().toLowerCase() ==
                      pref.toLowerCase()) {
                    _dietaryController.clear();
                  } else {
                    _dietaryController.text = pref;
                  }
                });
              },
              onAddExclusion: _addExclusionFromInput,
              onQuickExclusionTap: (item) {
                setState(() {
                  _addExclusionValue(item);
                });
              },
              onRemoveExclusion: (item) {
                setState(() {
                  _excludedItems.remove(item);
                });
              },
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    key: const ValueKey('ai_submit_button'),
                    onPressed: aiState.isBusy
                        ? null
                        : () => _submit(availableSummaries),
                    icon: const Icon(Icons.auto_awesome),
                    label: Text(
                      aiState.isBusy ? 'Đang gợi ý...' : 'Gợi ý món ăn',
                    ),
                  ),
                ),
                if (aiState.isBusy) ...[
                  const SizedBox(width: 12),
                  OutlinedButton.icon(
                    key: const ValueKey('ai_cancel_button'),
                    onPressed: () {
                      ref
                          .read(aiSuggestionsControllerProvider.notifier)
                          .cancel();
                    },
                    icon: const Icon(Icons.stop_circle_outlined),
                    label: const Text('Hủy'),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 16),
            _AiResultSection(
              state: aiState,
              onRetry: () {
                ref.read(aiSuggestionsControllerProvider.notifier).retry();
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _PantrySelectionCard extends StatelessWidget {
  const _PantrySelectionCard({
    required this.summariesAsync,
    required this.availableSummaries,
    required this.selectedIds,
    required this.enabled,
    required this.onToggle,
    required this.onSelectAll,
    required this.onClearAll,
  });

  final AsyncValue<List<IngredientPantrySummary>> summariesAsync;
  final List<IngredientPantrySummary> availableSummaries;
  final Set<String> selectedIds;
  final bool enabled;
  final ValueChanged<String> onToggle;
  final VoidCallback onSelectAll;
  final VoidCallback onClearAll;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Nguyên liệu từ kho (${selectedIds.length}/${availableSummaries.length})',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                if (availableSummaries.isNotEmpty) ...[
                  TextButton(
                    onPressed: enabled ? onSelectAll : null,
                    child: const Text('Chọn hết'),
                  ),
                  if (selectedIds.isNotEmpty)
                    TextButton(
                      onPressed: enabled ? onClearAll : null,
                      child: const Text('Bỏ chọn'),
                    ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            summariesAsync.when(
              loading: () => const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: LinearProgressIndicator(),
              ),
              error: (err, _) => Text(
                'Không đọc được danh sách kho: $err',
                style: TextStyle(color: theme.colorScheme.error),
              ),
              data: (_) {
                if (availableSummaries.isEmpty) {
                  return Text(
                    'Kho chưa có nguyên liệu còn tồn. Bạn vẫn có thể nhập yêu cầu món ăn bên dưới.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  );
                }
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: availableSummaries
                      .map((summary) {
                        final isSelected = selectedIds.contains(
                          summary.ingredient.id,
                        );
                        return FilterChip(
                          label: Text(
                            '${summary.ingredient.name} (${summary.totalQuantity.formatDisplay()})',
                          ),
                          selected: isSelected,
                          onSelected: enabled
                              ? (_) => onToggle(summary.ingredient.id)
                              : null,
                        );
                      })
                      .toList(growable: false),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _RequestOptionsCard extends StatelessWidget {
  const _RequestOptionsCard({
    required this.servings,
    required this.maxMinutes,
    required this.quickMinutes,
    required this.quickPreferences,
    required this.quickExclusions,
    required this.minutesController,
    required this.dietaryController,
    required this.excludedInputController,
    required this.noteController,
    required this.excludedItems,
    required this.enabled,
    required this.onServingsChanged,
    required this.onMinutesSelected,
    required this.onPreferenceTap,
    required this.onAddExclusion,
    required this.onQuickExclusionTap,
    required this.onRemoveExclusion,
  });

  final int servings;
  final int maxMinutes;
  final List<int> quickMinutes;
  final List<String> quickPreferences;
  final List<String> quickExclusions;
  final TextEditingController minutesController;
  final TextEditingController dietaryController;
  final TextEditingController excludedInputController;
  final TextEditingController noteController;
  final List<String> excludedItems;
  final bool enabled;
  final ValueChanged<int> onServingsChanged;
  final ValueChanged<int> onMinutesSelected;
  final ValueChanged<String> onPreferenceTap;
  final VoidCallback onAddExclusion;
  final ValueChanged<String> onQuickExclusionTap;
  final ValueChanged<String> onRemoveExclusion;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Tùy chọn món ăn', style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            Row(
              children: [
                const Expanded(child: Text('Số người ăn (khẩu phần)')),
                IconButton(
                  tooltip: 'Giảm khẩu phần',
                  onPressed: enabled && servings > 1
                      ? () => onServingsChanged(servings - 1)
                      : null,
                  icon: const Icon(Icons.remove_circle_outline),
                ),
                Text(
                  '$servings',
                  key: const ValueKey('ai_servings_value'),
                  style: theme.textTheme.titleMedium,
                ),
                IconButton(
                  tooltip: 'Tăng khẩu phần',
                  onPressed: enabled && servings < 20
                      ? () => onServingsChanged(servings + 1)
                      : null,
                  icon: const Icon(Icons.add_circle_outline),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              'Thời gian nấu tối đa (phút)',
              style: theme.textTheme.bodyLarge,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: quickMinutes
                  .map((minutes) {
                    return ChoiceChip(
                      label: Text('$minutes phút'),
                      selected: minutesController.text.trim() == '$minutes',
                      onSelected: enabled
                          ? (_) => onMinutesSelected(minutes)
                          : null,
                    );
                  })
                  .toList(growable: false),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('ai_minutes_field'),
              controller: minutesController,
              enabled: enabled,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: 'Hoặc nhập số phút (1 - 480)',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('ai_dietary_field'),
              controller: dietaryController,
              enabled: enabled,
              decoration: const InputDecoration(
                labelText: 'Sở thích / yêu cầu ăn uống',
                hintText: 'VD: Món chay, ít dầu mỡ, món nước...',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: quickPreferences
                  .map((pref) {
                    return ActionChip(
                      label: Text(pref),
                      onPressed: enabled ? () => onPreferenceTap(pref) : null,
                    );
                  })
                  .toList(growable: false),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('ai_excluded_field'),
                    controller: excludedInputController,
                    enabled: enabled,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => onAddExclusion(),
                    decoration: const InputDecoration(
                      labelText: 'Nguyên liệu / món cần tránh',
                      hintText: 'VD: thịt, cá, hải sản...',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  key: const ValueKey('ai_add_exclusion_button'),
                  tooltip: 'Thêm điều kiện tránh',
                  onPressed: enabled ? onAddExclusion : null,
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ...excludedItems.map(
                  (item) => InputChip(
                    label: Text('Tránh: $item'),
                    onDeleted: enabled ? () => onRemoveExclusion(item) : null,
                  ),
                ),
                ...quickExclusions
                    .where(
                      (q) => !excludedItems.any(
                        (e) => e.toLowerCase() == q.toLowerCase(),
                      ),
                    )
                    .map(
                      (q) => ActionChip(
                        label: Text('+ $q'),
                        onPressed: enabled
                            ? () => onQuickExclusionTap(q)
                            : null,
                      ),
                    ),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('ai_note_field'),
              controller: noteController,
              enabled: enabled,
              decoration: const InputDecoration(
                labelText: 'Ghi chú thêm (tùy chọn)',
                hintText:
                    'VD: Ưu tiên dùng chảo chống dính, không cần lò nướng',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AiResultSection extends StatelessWidget {
  const _AiResultSection({required this.state, required this.onRetry});

  final AiSuggestionsState state;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    switch (state.status) {
      case AiSuggestionStatus.idle:
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Icon(
                  Icons.auto_awesome_outlined,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    'Chọn nguyên liệu kho hoặc nhập yêu cầu ăn uống rồi bấm "Gợi ý món ăn" để nhận công thức trực tiếp.',
                  ),
                ),
              ],
            ),
          ),
        );

      case AiSuggestionStatus.checkingNetwork:
      case AiSuggestionStatus.streaming:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LinearProgressIndicator(value: state.progressValue),
                    const SizedBox(height: 12),
                    Text(
                      state.progressMessage ?? 'Đang nhận gợi ý từ AI...',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
            ),
            if (state.streamedText.isNotEmpty) ...[
              const SizedBox(height: 12),
              Card(
                key: const ValueKey('ai_streaming_preview_card'),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Đang nhận nội dung từ AI...',
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 8),
                      SelectableText(
                        state.streamedText,
                        style: theme.textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        );

      case AiSuggestionStatus.cancelled:
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.cancel_outlined,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        state.progressMessage ?? 'Đã hủy yêu cầu gợi ý AI.',
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                  ],
                ),
                if (state.canRetry) ...[
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    key: const ValueKey('ai_retry_button'),
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Thử lại'),
                  ),
                ],
              ],
            ),
          ),
        );

      case AiSuggestionStatus.error:
        final isOffline = state.errorCode == 'offline';
        return Card(
          color: theme.colorScheme.errorContainer,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      isOffline ? Icons.wifi_off : Icons.error_outline,
                      color: theme.colorScheme.onErrorContainer,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isOffline
                            ? 'Không có kết nối mạng'
                            : 'Không thể tạo gợi ý',
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: theme.colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  state.errorMessage ?? 'Đã xảy ra lỗi không xác định.',
                  style: TextStyle(color: theme.colorScheme.onErrorContainer),
                ),
                if (state.canRetry) ...[
                  const SizedBox(height: 12),
                  FilledButton.tonalIcon(
                    key: const ValueKey('ai_retry_button'),
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Thử lại'),
                  ),
                ],
              ],
            ),
          ),
        );

      case AiSuggestionStatus.completed:
        final dish = state.resultDish;
        if (dish == null) {
          return const SizedBox.shrink();
        }
        return _CompletedDishCard(dish: dish, state: state);
    }
  }
}

class _CompletedDishCard extends ConsumerWidget {
  const _CompletedDishCard({required this.dish, required this.state});

  final AiSuggestedDish dish;
  final AiSuggestionsState state;

  Future<void> _editIngredient(
    BuildContext context,
    WidgetRef ref,
    int index,
    AiEditableDishIngredient item,
    List<Ingredient> catalog,
  ) async {
    final updated = await showDialog<AiEditableDishIngredient>(
      context: context,
      builder: (_) => _EditAiIngredientDialog(item: item, catalog: catalog),
    );
    if (updated != null) {
      ref
          .read(aiSuggestionsControllerProvider.notifier)
          .updateIngredientAt(index, updated);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final reconciliation = ref.watch(aiReconciliationProvider);
    final catalog =
        ref.watch(pantryIngredientsProvider).value ?? const <Ingredient>[];
    final items = state.editableIngredients;
    final savedRecipe = state.savedRecipe;

    return Card(
      key: const ValueKey('ai_result_dish_card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(dish.name, style: theme.textTheme.headlineSmall),
            if (dish.summary != null && dish.summary!.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(dish.summary!, style: theme.textTheme.bodyMedium),
            ],
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                Chip(
                  avatar: const Icon(Icons.people_outline, size: 18),
                  label: Text('${dish.servings} khẩu phần'),
                ),
                Chip(
                  avatar: const Icon(Icons.schedule, size: 18),
                  label: Text('${dish.estimatedMinutes} phút'),
                ),
                ...dish.dietaryTags.map((tag) => Chip(label: Text(tag))),
              ],
            ),
            if (state.excludedViolations.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'Món có thành phần cần tránh (${state.excludedViolations.join(', ')}). Hãy yêu cầu AI gợi ý món khác.',
                  style: TextStyle(color: theme.colorScheme.onErrorContainer),
                ),
              ),
            ],
            const SizedBox(height: 16),
            Text(
              'Nguyên liệu (chuẩn hóa & định lượng)',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            ...items.asMap().entries.map((entry) {
              final index = entry.key;
              final item = entry.value;
              final qtyText =
                  item.quantity?.formatDisplay() ??
                  (item.rawUnit != null && item.rawUnit!.isNotEmpty
                      ? item.rawUnit!
                      : 'Chưa có định lượng');
              final String statusNote;
              final Color statusColor;
              if (item.isOptional) {
                statusNote = 'Gia vị / tùy chọn';
                statusColor = theme.colorScheme.onSurfaceVariant;
              } else if (!item.isValidForSave) {
                statusNote = item.hasUnitConflict
                    ? 'Xung đột đơn vị với kho (${item.matchedIngredient!.defaultUnit.labelVi})'
                    : 'Cần bổ sung định lượng/đơn vị chuẩn để lưu';
                statusColor = theme.colorScheme.error;
              } else if (item.matchedIngredient != null) {
                statusNote = 'Khớp danh mục: ${item.matchedIngredient!.name}';
                statusColor = theme.colorScheme.primary;
              } else {
                statusNote = 'Sẽ tạo nguyên liệu mới trong danh mục';
                statusColor = theme.colorScheme.secondary;
              }

              return ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text('${item.displayName}: $qtyText'),
                subtitle: Text(
                  statusNote,
                  style: TextStyle(color: statusColor),
                ),
                trailing: savedRecipe == null
                    ? IconButton(
                        key: ValueKey('ai_edit_ingredient_$index'),
                        tooltip: 'Chỉnh sửa nguyên liệu',
                        onPressed: () =>
                            _editIngredient(context, ref, index, item, catalog),
                        icon: const Icon(Icons.edit_outlined),
                      )
                    : null,
              );
            }),
            const SizedBox(height: 16),
            Text('Đối chiếu kho hiện tại', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            if (reconciliation != null) ...[
              if (reconciliation.availableItems.isNotEmpty) ...[
                Text('Có sẵn đủ trong kho:', style: theme.textTheme.labelLarge),
                const SizedBox(height: 4),
                ...reconciliation.availableItems.map(
                  (avail) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        Icon(
                          Icons.check_circle_outline,
                          color: theme.colorScheme.primary,
                          size: 18,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '${avail.displayName}: cần ${avail.requiredQuantity.formatDisplay()} (kho còn ${avail.availableQuantity.formatDisplay()})',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              if (!reconciliation.hasMissing &&
                  reconciliation.incompleteItems.isEmpty)
                Row(
                  children: [
                    Icon(
                      Icons.check_circle_outline,
                      color: theme.colorScheme.primary,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text('Không cần bổ sung thêm nguyên liệu.'),
                    ),
                  ],
                )
              else if (reconciliation.hasMissing) ...[
                Text(
                  'Cần bổ sung (chỉ mang tính thông tin):',
                  style: theme.textTheme.labelLarge,
                ),
                const SizedBox(height: 4),
                ...reconciliation.missingItems.map((missing) {
                  final qtyText =
                      missing.missingQuantity?.formatDisplay() ??
                      (missing.rawUnit ?? '');
                  final statusLabel =
                      missing.missingStatus == AiMissingStatus.partial
                      ? 'Thiếu một phần'
                      : 'Chưa có trong kho';
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        Icon(
                          Icons.info_outline,
                          color: theme.colorScheme.tertiary,
                          size: 18,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '${missing.displayName}: thiếu $qtyText ($statusLabel)',
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ],
            ],
            const SizedBox(height: 16),
            Text('Các bước chế biến', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            ...dish.steps.asMap().entries.map((entry) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text('${entry.key + 1}. ${entry.value}'),
              );
            }),
            if (state.saveErrorMessage != null) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  state.saveErrorMessage!,
                  style: TextStyle(color: theme.colorScheme.onErrorContainer),
                ),
              ),
            ],
            const SizedBox(height: 16),
            if (savedRecipe == null)
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  key: const ValueKey('ai_save_recipe_button'),
                  onPressed:
                      state.isSaving || state.excludedViolations.isNotEmpty
                      ? null
                      : () async {
                          await ref
                              .read(aiSuggestionsControllerProvider.notifier)
                              .saveDishToNotebook();
                        },
                  icon: state.isSaving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.bookmark_add_outlined),
                  label: Text(
                    state.isSaving ? 'Đang lưu...' : 'Lưu vào sổ tay',
                  ),
                ),
              )
            else
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.bookmark_added,
                      color: theme.colorScheme.onPrimaryContainer,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Đã lưu "${savedRecipe.name}" vào sổ tay.',
                        style: TextStyle(
                          color: theme.colorScheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                    TextButton(
                      key: const ValueKey('ai_open_saved_recipe_button'),
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                RecipeDetailPage(recipeId: savedRecipe.id),
                          ),
                        );
                      },
                      child: const Text('Xem món'),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _EditAiIngredientDialog extends StatefulWidget {
  const _EditAiIngredientDialog({required this.item, required this.catalog});

  final AiEditableDishIngredient item;
  final List<Ingredient> catalog;

  @override
  State<_EditAiIngredientDialog> createState() =>
      _EditAiIngredientDialogState();
}

class _EditAiIngredientDialogState extends State<_EditAiIngredientDialog> {
  late final TextEditingController _qtyController;
  Ingredient? _selectedCatalog;
  late MeasurementUnit _selectedUnit;
  late bool _isOptional;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _selectedCatalog = widget.item.matchedIngredient;
    _selectedUnit =
        widget.item.quantity?.unit ??
        _selectedCatalog?.defaultUnit ??
        MeasurementUnit.gram;
    _isOptional = widget.item.isOptional;
    _qtyController = TextEditingController(
      text: widget.item.quantity != null
          ? '${widget.item.quantity!.toDouble()}'
          : '',
    );
  }

  @override
  void dispose() {
    _qtyController.dispose();
    super.dispose();
  }

  List<MeasurementUnit> get _allowedUnits {
    if (_selectedCatalog != null) {
      return MeasurementUnit.values
          .where((u) => u.isCompatibleWith(_selectedCatalog!.defaultUnit))
          .toList(growable: false);
    }
    return MeasurementUnit.values;
  }

  void _save() {
    ExactQuantity? parsedQty;
    final rawQty = _qtyController.text.trim();
    if (!_isOptional || rawQty.isNotEmpty) {
      final parsed = double.tryParse(rawQty.replaceAll(',', '.'));
      if (parsed == null || parsed <= 0) {
        setState(() {
          _errorText = 'Vui lòng nhập số lượng lớn hơn 0.';
        });
        return;
      }
      parsedQty = ExactQuantity.fromDecimal(parsed, _selectedUnit);
    }

    Navigator.of(context).pop(
      widget.item.copyWith(
        matchedIngredient: _selectedCatalog,
        clearMatchedIngredient: _selectedCatalog == null,
        quantity: parsedQty,
        clearQuantity: parsedQty == null,
        isOptional: _isOptional,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final allowedUnits = _allowedUnits;
    if (!allowedUnits.contains(_selectedUnit)) {
      _selectedUnit = allowedUnits.first;
    }

    return AlertDialog(
      title: Text('Chuẩn hóa: ${widget.item.name}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SearchablePickerField<Ingredient?>(
              labelText: 'Ánh xạ danh mục chuẩn',
              sheetTitle: 'Chọn nguyên liệu chuẩn',
              selectedValue: _selectedCatalog,
              valueMatcher: (a, b) => a?.id == b?.id,
              options: [
                const PickerOption<Ingredient?>(
                  value: null,
                  label: 'Tạo nguyên liệu mới khi lưu',
                  subtitle: 'Thêm vào danh mục kho nếu là nguyên liệu chính',
                ),
                ...widget.catalog.map(
                  (ing) => PickerOption<Ingredient?>(
                    value: ing,
                    label: ing.name,
                    subtitle: 'Đơn vị mặc định: ${ing.defaultUnit.labelVi}',
                  ),
                ),
              ],
              onChanged: (value) {
                setState(() {
                  _selectedCatalog = value;
                  if (value != null &&
                      !_selectedUnit.isCompatibleWith(value.defaultUnit)) {
                    _selectedUnit = value.defaultUnit;
                  }
                });
              },
            ),
            const SizedBox(height: 12),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _isOptional,
              title: const Text(
                'Gia vị / tùy chọn (không bắt buộc định lượng)',
              ),
              onChanged: (val) => setState(() => _isOptional = val ?? false),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('ai_edit_qty_field'),
                    controller: _qtyController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: 'Định lượng',
                      errorText: _errorText,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                DropdownButton<MeasurementUnit>(
                  value: _selectedUnit,
                  items: allowedUnits
                      .map(
                        (u) =>
                            DropdownMenuItem(value: u, child: Text(u.labelVi)),
                      )
                      .toList(growable: false),
                  onChanged: (u) {
                    if (u != null) {
                      setState(() => _selectedUnit = u);
                    }
                  },
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Hủy'),
        ),
        FilledButton(
          key: const ValueKey('ai_edit_ingredient_save_button'),
          onPressed: _save,
          child: const Text('Áp dụng'),
        ),
      ],
    );
  }
}
