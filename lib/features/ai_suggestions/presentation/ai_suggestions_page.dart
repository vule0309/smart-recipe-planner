import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/quantity/exact_quantity.dart';
import '../../../core/quantity/measurement_unit.dart';
import '../../../core/time/local_date.dart';
import '../../../core/widgets/searchable_picker_field.dart';
import '../../pantry/domain/ingredient.dart';
import '../../pantry/domain/pantry_summary.dart';
import '../../pantry/presentation/pantry_controller.dart';
import '../../recipes/presentation/recipe_detail_page.dart';
import '../domain/ai_dish_pantry_reconciler.dart';
import '../domain/ai_streaming_preview_parser.dart';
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
  bool _isFormCollapsed = false;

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

    setState(() => _isFormCollapsed = true);
    ref
        .read(aiSuggestionsControllerProvider.notifier)
        .generateSuggestion(request);
  }

  String _buildRequestSummaryText() {
    final parsedMinutes = int.tryParse(_minutesController.text.trim());
    final effectiveMinutes = parsedMinutes ?? _maxMinutes;
    final parts = <String>[
      '${_selectedIngredientIds.length} nguyên liệu',
      '$_servings người',
      '≤ $effectiveMinutes phút',
    ];
    final dietary = _dietaryController.text.trim();
    if (dietary.isNotEmpty) {
      parts.add(dietary);
    }
    if (_excludedItems.isNotEmpty) {
      parts.add('tránh ${_excludedItems.length} món');
    }
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final summariesAsync = ref.watch(pantrySummariesProvider);
    final warningDays = ref.watch(expiryWarningDaysProvider);
    final aiState = ref.watch(aiSuggestionsControllerProvider);
    final today = LocalDate.today();

    final availableSummaries =
        (summariesAsync.value ?? const <IngredientPantrySummary>[])
            .where((s) => s.totalQuantity.millis > 0)
            .toList(growable: false);
    final expiringSoonIds = availableSummaries
        .where((s) => s.hasExpiringSoonOn(today, warningDays: warningDays))
        .map((s) => s.ingredient.id)
        .toSet();

    final showCollapsedForm =
        _isFormCollapsed && aiState.status != AiSuggestionStatus.idle;

    return Scaffold(
      appBar: AppBar(
        title: const Text('AI gợi ý món ăn'),
        actions: [
          if (aiState.status != AiSuggestionStatus.idle && !aiState.isBusy)
            IconButton(
              tooltip: 'Làm mới gợi ý',
              onPressed: () {
                setState(() => _isFormCollapsed = false);
                ref.read(aiSuggestionsControllerProvider.notifier).reset();
              },
              icon: const Icon(Icons.refresh),
            ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showCollapsedForm)
              _CollapsedRequestSummaryCard(
                summaryText: _buildRequestSummaryText(),
                enabled: !aiState.isBusy,
                onExpand: () => setState(() => _isFormCollapsed = false),
              )
            else ...[
              _PantrySelectionCard(
                summariesAsync: summariesAsync,
                availableSummaries: availableSummaries,
                expiringSoonIds: expiringSoonIds,
                selectedIds: _selectedIngredientIds,
                enabled: !aiState.isBusy,
                onToggle: (id) {
                  setState(() {
                    if (!_selectedIngredientIds.remove(id)) {
                      _selectedIngredientIds.add(id);
                    }
                  });
                },
                onSelectExpiringSoon: () {
                  setState(() {
                    _selectedIngredientIds.addAll(expiringSoonIds);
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
            ],
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    key: const ValueKey('ai_submit_button'),
                    onPressed: aiState.isBusy
                        ? null
                        : () => _submit(availableSummaries),
                    icon: aiState.isBusy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.restaurant_menu_rounded),
                    label: Text(
                      aiState.isBusy
                          ? 'Đang gợi ý...'
                          : (aiState.status == AiSuggestionStatus.completed
                                ? 'Gợi ý món khác'
                                : 'Gợi ý món ăn'),
                    ),
                  ),
                ),
                if (aiState.isBusy) ...[
                  const SizedBox(width: 10),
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

class _CollapsedRequestSummaryCard extends StatelessWidget {
  const _CollapsedRequestSummaryCard({
    required this.summaryText,
    required this.enabled,
    required this.onExpand,
  });

  final String summaryText;
  final bool enabled;
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Card(
      key: const ValueKey('ai_collapsed_summary_card'),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: enabled ? onExpand : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.tune_rounded,
                  size: 18,
                  color: colorScheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Yêu cầu hiện tại',
                      style: textTheme.labelMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      summaryText,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: enabled ? onExpand : null,
                child: const Text('Chỉnh sửa'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PantrySelectionCard extends StatefulWidget {
  const _PantrySelectionCard({
    required this.summariesAsync,
    required this.availableSummaries,
    required this.expiringSoonIds,
    required this.selectedIds,
    required this.enabled,
    required this.onToggle,
    required this.onSelectExpiringSoon,
    required this.onSelectAll,
    required this.onClearAll,
  });

  final AsyncValue<List<IngredientPantrySummary>> summariesAsync;
  final List<IngredientPantrySummary> availableSummaries;
  final Set<String> expiringSoonIds;
  final Set<String> selectedIds;
  final bool enabled;
  final ValueChanged<String> onToggle;
  final VoidCallback onSelectExpiringSoon;
  final VoidCallback onSelectAll;
  final VoidCallback onClearAll;

  @override
  State<_PantrySelectionCard> createState() => _PantrySelectionCardState();
}

class _PantrySelectionCardState extends State<_PantrySelectionCard> {
  static const int _initialVisibleLimit = 10;
  bool _showAll = false;
  String _filterQuery = '';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final available = widget.availableSummaries;
    final normalizedQuery = _filterQuery.trim().toLowerCase();
    final filtered = normalizedQuery.isEmpty
        ? available
        : available
              .where(
                (s) =>
                    s.ingredient.name.toLowerCase().contains(normalizedQuery),
              )
              .toList(growable: false);

    final shouldTruncate =
        !_showAll &&
        normalizedQuery.isEmpty &&
        filtered.length > _initialVisibleLimit;
    final visibleList = shouldTruncate
        ? filtered.take(_initialVisibleLimit).toList(growable: false)
        : filtered;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.kitchen_outlined,
                  size: 20,
                  color: colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Nguyên liệu từ kho (${widget.selectedIds.length}/${available.length})',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            if (available.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (widget.expiringSoonIds.isNotEmpty)
                    ActionChip(
                      avatar: Icon(
                        Icons.schedule_rounded,
                        size: 16,
                        color: colorScheme.tertiary,
                      ),
                      label: Text(
                        'Ưu tiên sắp hết hạn (${widget.expiringSoonIds.length})',
                      ),
                      onPressed: widget.enabled
                          ? widget.onSelectExpiringSoon
                          : null,
                    ),
                  ActionChip(
                    label: const Text('Chọn hết'),
                    onPressed: widget.enabled ? widget.onSelectAll : null,
                  ),
                  if (widget.selectedIds.isNotEmpty)
                    ActionChip(
                      label: const Text('Bỏ chọn'),
                      onPressed: widget.enabled ? widget.onClearAll : null,
                    ),
                ],
              ),
            ],
            if (available.length > 6) ...[
              const SizedBox(height: 10),
              TextField(
                enabled: widget.enabled,
                onChanged: (value) => setState(() => _filterQuery = value),
                decoration: const InputDecoration(
                  hintText: 'Lọc nhanh nguyên liệu trong kho...',
                  prefixIcon: Icon(Icons.search, size: 20),
                  isDense: true,
                ),
              ),
            ],
            const SizedBox(height: 10),
            widget.summariesAsync.when(
              loading: () => const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: LinearProgressIndicator(),
              ),
              error: (err, _) => Text(
                'Không đọc được danh sách kho: $err',
                style: TextStyle(color: colorScheme.error),
              ),
              data: (_) {
                if (available.isEmpty) {
                  return Text(
                    'Kho chưa có nguyên liệu còn tồn. Bạn vẫn có thể nhập yêu cầu món ăn bên dưới.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  );
                }
                if (visibleList.isEmpty) {
                  return Text(
                    'Không tìm thấy nguyên liệu phù hợp.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: visibleList
                          .map((summary) {
                            final isSelected = widget.selectedIds.contains(
                              summary.ingredient.id,
                            );
                            return FilterChip(
                              label: Text(
                                '${summary.ingredient.name} (${summary.totalQuantity.formatDisplay()})',
                              ),
                              selected: isSelected,
                              onSelected: widget.enabled
                                  ? (_) =>
                                        widget.onToggle(summary.ingredient.id)
                                  : null,
                            );
                          })
                          .toList(growable: false),
                    ),
                    if (filtered.length > _initialVisibleLimit &&
                        normalizedQuery.isEmpty) ...[
                      const SizedBox(height: 6),
                      TextButton(
                        onPressed: () => setState(() => _showAll = !_showAll),
                        child: Text(
                          _showAll
                              ? 'Thu gọn danh sách'
                              : 'Xem thêm ${filtered.length - _initialVisibleLimit} nguyên liệu',
                        ),
                      ),
                    ],
                  ],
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
    final colorScheme = theme.colorScheme;
    final currentDietary = dietaryController.text.trim().toLowerCase();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.tune_rounded, size: 20, color: colorScheme.primary),
                const SizedBox(width: 8),
                Text(
                  'Tùy chọn món ăn',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Số người ăn (khẩu phần)',
                    style: TextStyle(fontWeight: FontWeight.w500),
                  ),
                ),
                Container(
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: colorScheme.outlineVariant.withValues(alpha: 0.7),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Giảm khẩu phần',
                        onPressed: enabled && servings > 1
                            ? () => onServingsChanged(servings - 1)
                            : null,
                        icon: const Icon(Icons.remove, size: 18),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Text(
                          '$servings',
                          key: const ValueKey('ai_servings_value'),
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Tăng khẩu phần',
                        onPressed: enabled && servings < 20
                            ? () => onServingsChanged(servings + 1)
                            : null,
                        icon: const Icon(Icons.add, size: 18),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              'Thời gian nấu tối đa',
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 40,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: quickMinutes.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final minutes = quickMinutes[index];
                  return ChoiceChip(
                    label: Text('$minutes phút'),
                    showCheckmark: false,
                    selected: minutesController.text.trim() == '$minutes',
                    onSelected: enabled
                        ? (_) => onMinutesSelected(minutes)
                        : null,
                  );
                },
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const ValueKey('ai_minutes_field'),
              controller: minutesController,
              enabled: enabled,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: 'Hoặc nhập số phút (1 - 480)',
                suffixText: 'phút',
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
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 40,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: quickPreferences.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final pref = quickPreferences[index];
                  return ChoiceChip(
                    label: Text(pref),
                    showCheckmark: false,
                    selected: currentDietary == pref.toLowerCase(),
                    onSelected: enabled ? (_) => onPreferenceTap(pref) : null,
                  );
                },
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Divider(height: 1),
            ),
            Text(
              'Hạn chế & ghi chú',
              style: theme.textTheme.labelLarge?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 10),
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
                      isDense: true,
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
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('ai_note_field'),
              controller: noteController,
              enabled: enabled,
              decoration: const InputDecoration(
                labelText: 'Ghi chú thêm (tùy chọn)',
                hintText:
                    'VD: Ưu tiên dùng chảo chống dính, không cần lò nướng',
                isDense: true,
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
    final colorScheme = theme.colorScheme;

    switch (state.status) {
      case AiSuggestionStatus.idle:
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.soup_kitchen_outlined,
                    size: 20,
                    color: colorScheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Chọn nguyên liệu kho hoặc nhập yêu cầu ăn uống rồi bấm "Gợi ý món ăn" để nhận công thức chi tiết.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );

      case AiSuggestionStatus.checkingNetwork:
      case AiSuggestionStatus.streaming:
        final preview = state.streamedText.isNotEmpty
            ? const AiStreamingPreviewParser().parse(state.streamedText)
            : null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: state.progressValue,
                        minHeight: 6,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      state.progressMessage ?? 'Đang tìm công thức phù hợp...',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (preview != null) ...[
              const SizedBox(height: 12),
              _StreamingRecipePreviewCard(preview: preview),
            ],
          ],
        );

      case AiSuggestionStatus.cancelled:
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Icon(
                  Icons.cancel_outlined,
                  color: colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    state.progressMessage ?? 'Đã hủy yêu cầu gợi ý AI.',
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
                if (state.canRetry) ...[
                  const SizedBox(width: 8),
                  OutlinedButton(
                    key: const ValueKey('ai_retry_button'),
                    onPressed: onRetry,
                    child: const Text('Thử lại'),
                  ),
                ],
              ],
            ),
          ),
        );

      case AiSuggestionStatus.error:
        final isOffline = state.errorCode == 'offline';
        return Card(
          color: colorScheme.errorContainer,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      isOffline ? Icons.wifi_off : Icons.error_outline,
                      color: colorScheme.onErrorContainer,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isOffline
                            ? 'Không có kết nối mạng'
                            : 'Không thể tạo gợi ý',
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: colorScheme.onErrorContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  state.errorMessage ?? 'Đã xảy ra lỗi không xác định.',
                  style: TextStyle(color: colorScheme.onErrorContainer),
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

class _StreamingRecipePreviewCard extends StatelessWidget {
  const _StreamingRecipePreviewCard({required this.preview});

  final AiStreamingDishPreview preview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (!preview.hasContent) {
      return Card(
        key: const ValueKey('ai_streaming_preview_card'),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.soup_kitchen_outlined,
                    size: 20,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Đang lên ý tưởng món ăn phù hợp...',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _PlaceholderBar(widthFactor: 0.65, colorScheme: colorScheme),
              const SizedBox(height: 8),
              _PlaceholderBar(widthFactor: 0.9, colorScheme: colorScheme),
              const SizedBox(height: 8),
              _PlaceholderBar(widthFactor: 0.45, colorScheme: colorScheme),
            ],
          ),
        ),
      );
    }

    return Card(
      key: const ValueKey('ai_streaming_preview_card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    preview.name ?? 'Đang gợi ý món ăn...',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    'Đang soạn',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colorScheme.onPrimaryContainer,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            if (preview.summary != null) ...[
              const SizedBox(height: 6),
              Text(
                preview.summary!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (preview.servings != null ||
                preview.estimatedMinutes != null ||
                preview.dietaryTags.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (preview.servings != null)
                    _MetaBadge(
                      icon: Icons.people_outline,
                      label: '${preview.servings} khẩu phần',
                    ),
                  if (preview.estimatedMinutes != null)
                    _MetaBadge(
                      icon: Icons.schedule,
                      label: '${preview.estimatedMinutes} phút',
                    ),
                  ...preview.dietaryTags.map((tag) => _MetaBadge(label: tag)),
                ],
              ),
            ],
            if (preview.ingredients.isNotEmpty) ...[
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Divider(height: 1),
              ),
              Text(
                'Nguyên liệu',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              ...preview.ingredients.map(
                (ing) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: colorScheme.onSurfaceVariant,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          ing.formattedLine,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            if (preview.steps.isNotEmpty) ...[
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Divider(height: 1),
              ),
              Text(
                'Các bước chế biến',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              ...preview.steps.asMap().entries.map(
                (entry) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 22,
                        height: 22,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: colorScheme.primaryContainer,
                          shape: BoxShape.circle,
                        ),
                        child: Text(
                          '${entry.key + 1}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colorScheme.onPrimaryContainer,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            entry.value,
                            style: theme.textTheme.bodyMedium,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PlaceholderBar extends StatelessWidget {
  const _PlaceholderBar({required this.widthFactor, required this.colorScheme});

  final double widthFactor;
  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context) {
    return FractionallySizedBox(
      widthFactor: widthFactor,
      child: Container(
        height: 12,
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(6),
        ),
      ),
    );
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
    final colorScheme = theme.colorScheme;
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
            Text(
              dish.name,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            if (dish.summary != null && dish.summary!.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                dish.summary!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _MetaBadge(
                  icon: Icons.people_outline,
                  label: '${dish.servings} khẩu phần',
                ),
                _MetaBadge(
                  icon: Icons.schedule,
                  label: '${dish.estimatedMinutes} phút',
                ),
                ...dish.dietaryTags.map((tag) => _MetaBadge(label: tag)),
              ],
            ),
            if (state.excludedViolations.isNotEmpty) ...[
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'Món có thành phần cần tránh (${state.excludedViolations.join(', ')}). Hãy yêu cầu AI gợi ý món khác.',
                  style: TextStyle(color: colorScheme.onErrorContainer),
                ),
              ),
            ],
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Divider(height: 1),
            ),
            Text(
              'Nguyên liệu',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            ...items.asMap().entries.map((entry) {
              final index = entry.key;
              final item = entry.value;
              final qtyText =
                  item.quantity?.formatDisplay() ??
                  (item.rawUnit != null && item.rawUnit!.isNotEmpty
                      ? item.rawUnit!
                      : 'Chưa có định lượng');
              final String? warningNote;
              if (!item.isOptional && !item.isValidForSave) {
                warningNote = item.hasUnitConflict
                    ? 'Đơn vị chưa khớp với kho (${item.matchedIngredient!.defaultUnit.labelVi}), hãy chỉnh lại trước khi lưu'
                    : 'Cần bổ sung định lượng hoặc đơn vị chuẩn trước khi lưu';
              } else {
                warningNote = null;
              }
              final hasWarning = warningNote != null;

              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: hasWarning
                            ? colorScheme.error
                            : colorScheme.onSurfaceVariant,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.isOptional
                                ? '${item.displayName}: $qtyText (tùy chọn)'
                                : '${item.displayName}: $qtyText',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          if (hasWarning) ...[
                            const SizedBox(height: 2),
                            Text(
                              warningNote,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.error,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (savedRecipe == null && hasWarning)
                      IconButton(
                        key: ValueKey('ai_edit_ingredient_$index'),
                        tooltip: 'Chỉnh sửa nguyên liệu',
                        onPressed: () =>
                            _editIngredient(context, ref, index, item, catalog),
                        icon: Icon(
                          Icons.edit_outlined,
                          size: 18,
                          color: colorScheme.error,
                        ),
                      ),
                  ],
                ),
              );
            }),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Divider(height: 1),
            ),
            Text(
              'Đối chiếu kho hiện tại',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            if (reconciliation != null) ...[
              if (reconciliation.availableItems.isNotEmpty)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colorScheme.secondaryContainer.withValues(
                      alpha: 0.55,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Có sẵn đủ trong kho',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: colorScheme.onSecondaryContainer,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      ...reconciliation.availableItems.map(
                        (avail) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Row(
                            children: [
                              Icon(
                                Icons.check_circle_outline,
                                color: colorScheme.secondary,
                                size: 18,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '${avail.displayName}: cần ${avail.requiredQuantity.formatDisplay()} (kho còn ${avail.availableQuantity.formatDisplay()})',
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              if (!reconciliation.hasMissing &&
                  reconciliation.incompleteItems.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colorScheme.secondaryContainer.withValues(
                      alpha: 0.45,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.check_circle_outline,
                        color: colorScheme.secondary,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text('Không cần bổ sung thêm nguyên liệu.'),
                      ),
                    ],
                  ),
                )
              else if (reconciliation.hasMissing)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colorScheme.tertiaryContainer.withValues(
                      alpha: 0.55,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Cần bổ sung',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: colorScheme.onTertiaryContainer,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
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
                                color: colorScheme.tertiary,
                                size: 18,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '${missing.displayName}: thiếu $qtyText ($statusLabel)',
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                    ],
                  ),
                ),
            ],
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Divider(height: 1),
            ),
            Text(
              'Các bước chế biến',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            ...dish.steps.asMap().entries.map((entry) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 24,
                      height: 24,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: colorScheme.primaryContainer,
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        '${entry.key + 1}',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colorScheme.onPrimaryContainer,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          entry.value,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }),
            if (state.saveErrorMessage != null) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  state.saveErrorMessage!,
                  style: TextStyle(color: colorScheme.onErrorContainer),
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
                  color: colorScheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.bookmark_added,
                      color: colorScheme.onSecondaryContainer,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Đã lưu "${savedRecipe.name}" vào sổ tay.',
                        style: TextStyle(
                          color: colorScheme.onSecondaryContainer,
                          fontWeight: FontWeight.w500,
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

class _MetaBadge extends StatelessWidget {
  const _MetaBadge({this.icon, required this.label});

  final IconData? icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(alpha: 0.7),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 15, color: colorScheme.onSurfaceVariant),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
        ],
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
