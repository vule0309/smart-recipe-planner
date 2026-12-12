import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/local_date.dart';
import '../../recipes/domain/recipe.dart';
import '../../recipes/presentation/recipe_controller.dart';
import '../../sync/presentation/sync_controller.dart';
import '../../sync/presentation/sync_resolution_sheet.dart';
import '../domain/meal_entry.dart';
import 'meal_check_page.dart';
import 'meal_entry_detail_page.dart';
import 'meal_plan_controller.dart';
import 'widgets/confirm_cooked_sheet.dart';

/// Weekly meal planner screen starting on Monday with week/month navigation.
class MealPlanPage extends ConsumerStatefulWidget {
  const MealPlanPage({super.key});

  @override
  ConsumerState<MealPlanPage> createState() => _MealPlanPageState();
}

class _MealPlanPageState extends ConsumerState<MealPlanPage> {
  bool _isMonthExpanded = false;
  late LocalDate _displayedMonth;

  @override
  void initState() {
    super.initState();
    _displayedMonth = ref.read(selectedMealDateProvider).firstDayOfMonth;
  }

  Future<void> _pickJumpDate(
    BuildContext context,
    LocalDate currentSelected,
  ) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(
        currentSelected.year,
        currentSelected.month,
        currentSelected.day,
      ),
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      helpText: 'Chọn ngày xem thực đơn',
      cancelText: 'Hủy',
      confirmText: 'Chọn',
    );
    if (picked == null || !mounted) return;
    final pickedLocal = LocalDate.fromDateTime(picked);
    ref.read(selectedMealDateProvider.notifier).selectDate(pickedLocal);
    setState(() {
      _displayedMonth = pickedLocal.firstDayOfMonth;
    });
  }

  void _goToToday() {
    final today = LocalDate.today();
    ref.read(selectedMealDateProvider.notifier).goToToday();
    setState(() {
      _displayedMonth = today.firstDayOfMonth;
    });
  }

  void _shiftMonth(int delta) {
    setState(() {
      _displayedMonth = _displayedMonth.addMonths(delta);
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<LocalDate>(selectedMealDateProvider, (_, next) {
      final nextMonth = next.firstDayOfMonth;
      if (_displayedMonth != nextMonth) {
        setState(() => _displayedMonth = nextMonth);
      }
    });

    final selectedDate = ref.watch(selectedMealDateProvider);
    final today = LocalDate.today();
    final weekStart = selectedDate.startOfWeekMonday();
    final weekEnd = weekStart.addDays(6);
    final weekEntriesAsync = ref.watch(weekMealEntriesProvider);
    final monthEntriesAsync = _isMonthExpanded
        ? ref.watch(monthGridMealEntriesProvider(_displayedMonth))
        : null;

    final headerMonth = _isMonthExpanded
        ? _displayedMonth
        : selectedDate.firstDayOfMonth;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Thực đơn tuần'),
        actions: [
          IconButton(
            tooltip: 'Chọn ngày trên lịch',
            onPressed: () => _pickJumpDate(context, selectedDate),
            icon: const Icon(Icons.date_range_outlined),
          ),
          TextButton(onPressed: _goToToday, child: const Text('Hôm nay')),
        ],
      ),
      body: Column(
        children: [
          _CalendarNavigationHeader(
            headerMonth: headerMonth,
            weekStart: weekStart,
            weekEnd: weekEnd,
            isMonthExpanded: _isMonthExpanded,
            onPrevious: _isMonthExpanded
                ? () => _shiftMonth(-1)
                : () => ref
                      .read(selectedMealDateProvider.notifier)
                      .previousWeek(),
            onNext: _isMonthExpanded
                ? () => _shiftMonth(1)
                : () => ref.read(selectedMealDateProvider.notifier).nextWeek(),
            onToggleMonthView: () {
              setState(() {
                _isMonthExpanded = !_isMonthExpanded;
                if (_isMonthExpanded) {
                  _displayedMonth = selectedDate.firstDayOfMonth;
                }
              });
            },
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeInOut,
            child: _isMonthExpanded
                ? _MonthCalendarGrid(
                    displayedMonth: _displayedMonth,
                    selectedDate: selectedDate,
                    today: today,
                    entries: monthEntriesAsync?.value ?? const [],
                    onSelectDate: (date) => ref
                        .read(selectedMealDateProvider.notifier)
                        .selectDate(date),
                    onSwipeMonth: _shiftMonth,
                  )
                : _WeekDayStrip(
                    weekStart: weekStart,
                    selectedDate: selectedDate,
                    today: today,
                    entries: weekEntriesAsync.value ?? const [],
                    onSelectDate: (date) => ref
                        .read(selectedMealDateProvider.notifier)
                        .selectDate(date),
                    onSwipeWeek: (delta) {
                      final notifier = ref.read(
                        selectedMealDateProvider.notifier,
                      );
                      if (delta < 0) {
                        notifier.previousWeek();
                      } else {
                        notifier.nextWeek();
                      }
                    },
                  ),
          ),
          const Divider(height: 1),
          _SelectedDateBanner(
            selectedDate: selectedDate,
            today: today,
            dishCount: weekEntriesAsync.value
                ?.where((e) => e.mealDate == selectedDate)
                .length,
          ),
          const Divider(height: 1),
          Expanded(
            child: weekEntriesAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('Không thể tải thực đơn tuần: $err'),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: () =>
                            ref.invalidate(weekMealEntriesProvider),
                        child: const Text('Thử lại'),
                      ),
                    ],
                  ),
                ),
              ),
              data: (entries) {
                final dayEntries = entries
                    .where((e) => e.mealDate == selectedDate)
                    .toList(growable: false);

                return RefreshIndicator(
                  onRefresh: () =>
                      ref.read(syncControllerProvider.notifier).syncNow(),
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(16),
                    children: [
                      for (final slot in MealSlot.values)
                        _MealSlotSection(
                          slot: slot,
                          mealDate: selectedDate,
                          entries: dayEntries
                              .where((e) => e.mealSlot == slot)
                              .toList(growable: false),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

String _formatTwoDigits(int value) => value.toString().padLeft(2, '0');

String _formatShortDate(LocalDate d) =>
    '${_formatTwoDigits(d.day)}/${_formatTwoDigits(d.month)}';

String _formatFullDate(LocalDate d) =>
    '${_formatTwoDigits(d.day)}/${_formatTwoDigits(d.month)}/${d.year}';

String _formatWeekRange(LocalDate start, LocalDate end) {
  if (start.year == end.year) {
    return '${_formatShortDate(start)} – ${_formatFullDate(end)}';
  }
  return '${_formatFullDate(start)} – ${_formatFullDate(end)}';
}

String _weekdayLabelVi(int weekday) {
  return switch (weekday) {
    DateTime.monday => 'Thứ Hai',
    DateTime.tuesday => 'Thứ Ba',
    DateTime.wednesday => 'Thứ Tư',
    DateTime.thursday => 'Thứ Năm',
    DateTime.friday => 'Thứ Sáu',
    DateTime.saturday => 'Thứ Bảy',
    DateTime.sunday => 'Chủ Nhật',
    _ => '',
  };
}

class _CalendarNavigationHeader extends StatelessWidget {
  const _CalendarNavigationHeader({
    required this.headerMonth,
    required this.weekStart,
    required this.weekEnd,
    required this.isMonthExpanded,
    required this.onPrevious,
    required this.onNext,
    required this.onToggleMonthView,
  });

  final LocalDate headerMonth;
  final LocalDate weekStart;
  final LocalDate weekEnd;
  final bool isMonthExpanded;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onToggleMonthView;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
      child: Row(
        children: [
          IconButton(
            tooltip: isMonthExpanded ? 'Tháng trước' : 'Tuần trước',
            onPressed: onPrevious,
            icon: const Icon(Icons.chevron_left),
          ),
          Expanded(
            child: Center(
              child: Tooltip(
                message: isMonthExpanded
                    ? 'Thu gọn lịch tuần'
                    : 'Mở lịch tháng',
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: onToggleMonthView,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 6,
                      horizontal: 14,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Tháng ${headerMonth.month}, ${headerMonth.year}',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              isMonthExpanded
                                  ? Icons.expand_less
                                  : Icons.expand_more,
                              size: 20,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ],
                        ),
                        if (!isMonthExpanded)
                          Text(
                            'Tuần ${_formatWeekRange(weekStart, weekEnd)}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: isMonthExpanded ? 'Tháng sau' : 'Tuần sau',
            onPressed: onNext,
            icon: const Icon(Icons.chevron_right),
          ),
        ],
      ),
    );
  }
}

class _SelectedDateBanner extends StatelessWidget {
  const _SelectedDateBanner({
    required this.selectedDate,
    required this.today,
    required this.dishCount,
  });

  final LocalDate selectedDate;
  final LocalDate today;
  final int? dishCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isToday = selectedDate == today;
    final dateText =
        '${_weekdayLabelVi(selectedDate.weekday)}, ${_formatFullDate(selectedDate)}';

    return Container(
      width: double.infinity,
      color: colorScheme.surfaceContainerLow,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          if (isToday) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              margin: const EdgeInsets.only(right: 8),
              decoration: BoxDecoration(
                color: colorScheme.primary,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                'Hôm nay',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colorScheme.onPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
          Expanded(
            child: Text(
              dateText,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: isToday ? colorScheme.primary : colorScheme.onSurface,
              ),
            ),
          ),
          if (dishCount != null)
            Text(
              dishCount == 0 ? 'Chưa có món' : '$dishCount món',
              style: theme.textTheme.labelMedium?.copyWith(
                color: dishCount! > 0
                    ? colorScheme.primary
                    : colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}

class _WeekDayStrip extends StatelessWidget {
  const _WeekDayStrip({
    required this.weekStart,
    required this.selectedDate,
    required this.today,
    required this.entries,
    required this.onSelectDate,
    required this.onSwipeWeek,
  });

  final LocalDate weekStart;
  final LocalDate selectedDate;
  final LocalDate today;
  final List<MealEntry> entries;
  final ValueChanged<LocalDate> onSelectDate;
  final ValueChanged<int> onSwipeWeek;

  static const _dayLabels = ['T2', 'T3', 'T4', 'T5', 'T6', 'T7', 'CN'];

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragEnd: (details) {
        final velocity = details.primaryVelocity ?? 0;
        if (velocity > 250) {
          onSwipeWeek(-1);
        } else if (velocity < -250) {
          onSwipeWeek(1);
        }
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            for (var i = 0; i < 7; i++)
              Expanded(
                child: Builder(
                  builder: (context) {
                    final date = weekStart.addDays(i);
                    final isSelected = date == selectedDate;
                    final isToday = date == today;
                    final count = entries
                        .where((e) => e.mealDate == date)
                        .length;
                    return InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => onSelectDate(date),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? colorScheme.primaryContainer
                              : Colors.transparent,
                          border: isToday
                              ? Border.all(
                                  color: colorScheme.primary,
                                  width: 1.5,
                                )
                              : null,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _dayLabels[i],
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(
                                    color: isSelected
                                        ? colorScheme.onPrimaryContainer
                                        : isToday
                                        ? colorScheme.primary
                                        : colorScheme.onSurfaceVariant,
                                    fontWeight: isToday
                                        ? FontWeight.w600
                                        : null,
                                  ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${date.day}',
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(
                                    color: isSelected
                                        ? colorScheme.onPrimaryContainer
                                        : isToday
                                        ? colorScheme.primary
                                        : null,
                                    fontWeight: isSelected || isToday
                                        ? FontWeight.bold
                                        : null,
                                  ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              count > 0 ? '$count món' : '·',
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(
                                    fontSize: 10,
                                    color: count > 0
                                        ? colorScheme.primary
                                        : colorScheme.outlineVariant,
                                  ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _MonthCalendarGrid extends StatelessWidget {
  const _MonthCalendarGrid({
    required this.displayedMonth,
    required this.selectedDate,
    required this.today,
    required this.entries,
    required this.onSelectDate,
    required this.onSwipeMonth,
  });

  final LocalDate displayedMonth;
  final LocalDate selectedDate;
  final LocalDate today;
  final List<MealEntry> entries;
  final ValueChanged<LocalDate> onSelectDate;
  final ValueChanged<int> onSwipeMonth;

  static const _dayLabels = ['T2', 'T3', 'T4', 'T5', 'T6', 'T7', 'CN'];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final gridStart = displayedMonth.firstDayOfMonth.startOfWeekMonday();

    final countsByDate = <LocalDate, int>{};
    for (final entry in entries) {
      countsByDate[entry.mealDate] = (countsByDate[entry.mealDate] ?? 0) + 1;
    }

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragEnd: (details) {
        final velocity = details.primaryVelocity ?? 0;
        if (velocity > 250) {
          onSwipeMonth(-1);
        } else if (velocity < -250) {
          onSwipeMonth(1);
        }
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                for (final label in _dayLabels)
                  Expanded(
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Text(
                          label,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            for (var row = 0; row < 6; row++)
              Row(
                children: [
                  for (var col = 0; col < 7; col++)
                    Expanded(
                      child: Builder(
                        builder: (context) {
                          final date = gridStart.addDays(row * 7 + col);
                          final isInMonth =
                              date.year == displayedMonth.year &&
                              date.month == displayedMonth.month;
                          final isSelected = date == selectedDate;
                          final isToday = date == today;
                          final count = countsByDate[date] ?? 0;

                          return InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () => onSelectDate(date),
                            child: Container(
                              margin: const EdgeInsets.all(1.5),
                              padding: const EdgeInsets.symmetric(vertical: 5),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? colorScheme.primaryContainer
                                    : Colors.transparent,
                                border: isToday
                                    ? Border.all(
                                        color: colorScheme.primary,
                                        width: 1.5,
                                      )
                                    : null,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '${date.day}',
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      fontWeight: isSelected || isToday
                                          ? FontWeight.bold
                                          : null,
                                      color: isSelected
                                          ? colorScheme.onPrimaryContainer
                                          : isToday
                                          ? colorScheme.primary
                                          : isInMonth
                                          ? colorScheme.onSurface
                                          : colorScheme.onSurfaceVariant
                                                .withValues(alpha: 0.4),
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Container(
                                    width: 5,
                                    height: 5,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: count > 0
                                          ? (isSelected
                                                ? colorScheme.primary
                                                : colorScheme.primary
                                                      .withValues(
                                                        alpha: isInMonth
                                                            ? 1.0
                                                            : 0.4,
                                                      ))
                                          : Colors.transparent,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _MealSlotSection extends ConsumerWidget {
  const _MealSlotSection({
    required this.slot,
    required this.mealDate,
    required this.entries,
  });

  final MealSlot slot;
  final LocalDate mealDate;
  final List<MealEntry> entries;

  IconData _slotIcon(MealSlot slot) {
    return switch (slot) {
      MealSlot.breakfast => Icons.free_breakfast_outlined,
      MealSlot.lunch => Icons.wb_sunny_outlined,
      MealSlot.dinner => Icons.nights_stay_outlined,
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(_slotIcon(slot), size: 20, color: colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Bữa ${slot.labelVi}',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: () => _pickRecipeAndAdd(context, ref),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Thêm món'),
                ),
              ],
            ),
            if (entries.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  'Chưa có món nào cho bữa ${slot.labelVi.toLowerCase()}.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            else ...[
              const SizedBox(height: 4),
              for (var i = 0; i < entries.length; i++) ...[
                if (i > 0) const Divider(height: 1),
                _MealEntryCardRow(
                  entry: entries[i],
                  onOpenDetail: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            MealEntryDetailPage(entryId: entries[i].id),
                      ),
                    );
                  },
                  onCook: () => ConfirmCookedSheet.show(context, entries[i]),
                  onEditServings: () => _editServings(context, ref, entries[i]),
                  onReplaceRecipe: () =>
                      _replaceRecipe(context, ref, entries[i]),
                  onDelete: () => _confirmDelete(context, ref, entries[i]),
                  onUndoCooked: () => _confirmUndo(context, ref, entries[i]),
                  onResolveSync: () => SyncResolutionSheet.showForMealEntry(
                    context,
                    ref,
                    entries[i].id,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            MealCheckPage(mealDate: mealDate, mealSlot: slot),
                      ),
                    );
                  },
                  icon: const Icon(Icons.fact_check_outlined, size: 18),
                  label: const Text('Kiểm tra nguyên liệu'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _pickRecipeAndAdd(BuildContext context, WidgetRef ref) async {
    final recipes = await ref.read(recipeControllerProvider).listRecipes();
    if (!context.mounted) return;
    if (recipes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Sổ tay món ăn đang trống. Hãy thêm món trong tab Sổ tay trước.',
          ),
        ),
      );
      return;
    }

    final selection = await _showRecipePickerDialog(context, recipes);
    if (selection == null || !context.mounted) return;

    final result = await ref
        .read(mealPlanControllerProvider)
        .addMealEntry(
          mealDate: mealDate,
          mealSlot: slot,
          recipe: selection.recipe,
          plannedServings: selection.servings,
        );
    if (!context.mounted) return;
    result.when(
      success: (_) {},
      failure: (err) =>
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(err.message))),
    );
  }

  Future<void> _replaceRecipe(
    BuildContext context,
    WidgetRef ref,
    MealEntry entry,
  ) async {
    final recipes = await ref.read(recipeControllerProvider).listRecipes();
    if (!context.mounted || recipes.isEmpty) return;

    final selection = await _showRecipePickerDialog(
      context,
      recipes,
      initialServings: entry.plannedServings,
    );
    if (selection == null || !context.mounted) return;

    final result = await ref
        .read(mealPlanControllerProvider)
        .replaceRecipe(
          entry.id,
          selection.recipe,
          plannedServings: selection.servings,
        );
    if (!context.mounted) return;
    result.when(
      success: (_) {},
      failure: (err) =>
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(err.message))),
    );
  }

  Future<void> _editServings(
    BuildContext context,
    WidgetRef ref,
    MealEntry entry,
  ) async {
    final nextServings = await showDialog<int>(
      context: context,
      builder: (_) =>
          _EditServingsDialog(initialServings: entry.plannedServings),
    );
    if (nextServings == null || !context.mounted) return;

    final result = await ref
        .read(mealPlanControllerProvider)
        .updateServings(entry.id, nextServings);
    if (!context.mounted) return;
    result.when(
      success: (_) {},
      failure: (err) =>
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(err.message))),
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    MealEntry entry,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Xóa món khỏi bữa?'),
        content: Text(
          'Xóa "${entry.snapshot.recipeName}" khỏi bữa ${slot.labelVi}?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Xóa'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    final result = await ref
        .read(mealPlanControllerProvider)
        .removeMealEntry(entry.id);
    if (!context.mounted) return;
    result.when(
      success: (_) {},
      failure: (err) =>
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(err.message))),
    );
  }

  Future<void> _confirmUndo(
    BuildContext context,
    WidgetRef ref,
    MealEntry entry,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Hoàn tác ghi nhận đã nấu?'),
        content: Text(
          'Hoàn lại đúng số lượng nguyên liệu đã trừ cho "${entry.snapshot.recipeName}" và giữ nguyên lịch sử.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Hoàn tác'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    final result = await ref
        .read(mealPlanControllerProvider)
        .undoCooked(entry.id);
    if (!context.mounted) return;
    result.when(
      success: (_) {},
      failure: (err) =>
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(err.message))),
    );
  }

  Future<({Recipe recipe, int servings})?> _showRecipePickerDialog(
    BuildContext context,
    List<Recipe> recipes, {
    int? initialServings,
  }) {
    return showDialog<({Recipe recipe, int servings})>(
      context: context,
      builder: (_) => _RecipePickerDialog(
        recipes: recipes,
        initialServings: initialServings,
      ),
    );
  }
}

class _EditServingsDialog extends StatefulWidget {
  const _EditServingsDialog({required this.initialServings});

  final int initialServings;

  @override
  State<_EditServingsDialog> createState() => _EditServingsDialogState();
}

class _EditServingsDialogState extends State<_EditServingsDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: widget.initialServings.toString(),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Chỉnh số khẩu phần'),
      content: TextField(
        controller: _controller,
        keyboardType: TextInputType.number,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: 'Số khẩu phần',
          border: OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Hủy'),
        ),
        FilledButton(
          onPressed: () {
            final n = int.tryParse(_controller.text.trim());
            if (n != null && n > 0) {
              Navigator.pop(context, n);
            }
          },
          child: const Text('Lưu'),
        ),
      ],
    );
  }
}

class _RecipePickerDialog extends StatefulWidget {
  const _RecipePickerDialog({required this.recipes, this.initialServings});

  final List<Recipe> recipes;
  final int? initialServings;

  @override
  State<_RecipePickerDialog> createState() => _RecipePickerDialogState();
}

class _RecipePickerDialogState extends State<_RecipePickerDialog> {
  late Recipe _selectedRecipe;
  late final TextEditingController _servingsController;

  @override
  void initState() {
    super.initState();
    _selectedRecipe = widget.recipes.first;
    _servingsController = TextEditingController(
      text: (widget.initialServings ?? _selectedRecipe.baseServings).toString(),
    );
  }

  @override
  void dispose() {
    _servingsController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Chọn món từ sổ tay'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<String>(
            initialValue: _selectedRecipe.id,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Món ăn',
              border: OutlineInputBorder(),
            ),
            items: widget.recipes
                .map(
                  (r) => DropdownMenuItem(
                    value: r.id,
                    child: Text(r.name, overflow: TextOverflow.ellipsis),
                  ),
                )
                .toList(growable: false),
            onChanged: (id) {
              if (id == null) return;
              final next = widget.recipes.firstWhere((r) => r.id == id);
              setState(() {
                _selectedRecipe = next;
                if (widget.initialServings == null) {
                  _servingsController.text = next.baseServings.toString();
                }
              });
            },
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _servingsController,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Số khẩu phần',
              border: OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Hủy'),
        ),
        FilledButton(
          onPressed: () {
            final servings = int.tryParse(_servingsController.text.trim());
            if (servings != null && servings > 0) {
              Navigator.pop(context, (
                recipe: _selectedRecipe,
                servings: servings,
              ));
            }
          },
          child: const Text('Xác nhận'),
        ),
      ],
    );
  }
}

class _MealEntryCardRow extends StatelessWidget {
  const _MealEntryCardRow({
    required this.entry,
    required this.onOpenDetail,
    required this.onCook,
    required this.onEditServings,
    required this.onReplaceRecipe,
    required this.onDelete,
    required this.onUndoCooked,
    required this.onResolveSync,
  });

  final MealEntry entry;
  final VoidCallback onOpenDetail;
  final VoidCallback onCook;
  final VoidCallback onEditServings;
  final VoidCallback onReplaceRecipe;
  final VoidCallback onDelete;
  final VoidCallback onUndoCooked;
  final VoidCallback onResolveSync;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final minutes = entry.snapshot.estimatedMinutes;

    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onOpenDetail,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      entry.snapshot.recipeName,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                if (entry.canModifyOrDelete)
                  PopupMenuButton<String>(
                    tooltip: 'Tùy chọn món',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    iconSize: 20,
                    onSelected: (action) {
                      if (action == 'servings') {
                        onEditServings();
                      } else if (action == 'replace') {
                        onReplaceRecipe();
                      } else if (action == 'delete') {
                        onDelete();
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'servings',
                        child: Text('Chỉnh khẩu phần'),
                      ),
                      PopupMenuItem(
                        value: 'replace',
                        child: Text('Thay món khác'),
                      ),
                      PopupMenuItem(
                        value: 'delete',
                        child: Text('Xóa khỏi bữa'),
                      ),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Icon(
                        Icons.people_outline,
                        size: 15,
                        color: colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '${entry.plannedServings} khẩu phần',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      if (minutes != null)
                        Text(
                          ' • $minutes phút',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                if (entry.canModifyOrDelete)
                  FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: onCook,
                    icon: const Icon(Icons.soup_kitchen_outlined, size: 16),
                    label: const Text('Nấu'),
                  )
                else if (entry.cookingStatus ==
                    MealCookingStatus.needsSyncResolution)
                  FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      backgroundColor: colorScheme.errorContainer,
                      foregroundColor: colorScheme.onErrorContainer,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: onResolveSync,
                    icon: const Icon(Icons.sync_problem_outlined, size: 16),
                    label: const Text('Cần xử lý đồng bộ'),
                  )
                else
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: colorScheme.primaryContainer.withValues(
                            alpha: 0.75,
                          ),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.check_circle,
                              size: 15,
                              color: colorScheme.primary,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Đã nấu',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: colorScheme.onPrimaryContainer,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 4),
                      TextButton(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          minimumSize: Size.zero,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                        ),
                        onPressed: onUndoCooked,
                        child: const Text('Hoàn tác'),
                      ),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
