import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/local_date.dart';
import '../../recipes/data/drift_recipe_repository.dart';
import '../../recipes/domain/recipe.dart';
import '../../sync/presentation/sync_resolution_sheet.dart';
import '../domain/meal_entry.dart';
import 'meal_check_page.dart';
import 'meal_entry_detail_page.dart';
import 'meal_plan_controller.dart';
import 'widgets/confirm_cooked_sheet.dart';

/// Weekly meal planner screen starting on Monday with day/slot scheduling.
class MealPlanPage extends ConsumerWidget {
  const MealPlanPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selectedDate = ref.watch(selectedMealDateProvider);
    final weekStart = selectedDate.startOfWeekMonday();
    final weekEnd = weekStart.addDays(6);
    final weekEntriesAsync = ref.watch(weekMealEntriesProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Thực đơn tuần'),
        actions: [
          TextButton(
            onPressed: () =>
                ref.read(selectedMealDateProvider.notifier).goToToday(),
            child: const Text('Hôm nay'),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  tooltip: 'Tuần trước',
                  onPressed: () => ref
                      .read(selectedMealDateProvider.notifier)
                      .previousWeek(),
                  icon: const Icon(Icons.chevron_left),
                ),
                Text(
                  '${_formatShortDate(weekStart)} – ${_formatShortDate(weekEnd)}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                IconButton(
                  tooltip: 'Tuần sau',
                  onPressed: () =>
                      ref.read(selectedMealDateProvider.notifier).nextWeek(),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          ),
          _WeekDayStrip(
            weekStart: weekStart,
            selectedDate: selectedDate,
            entries: weekEntriesAsync.value ?? const [],
            onSelectDate: (date) =>
                ref.read(selectedMealDateProvider.notifier).selectDate(date),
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

                return ListView(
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
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  String _formatShortDate(LocalDate d) {
    final day = d.day.toString().padLeft(2, '0');
    final month = d.month.toString().padLeft(2, '0');
    return '$day/$month';
  }
}

class _WeekDayStrip extends StatelessWidget {
  const _WeekDayStrip({
    required this.weekStart,
    required this.selectedDate,
    required this.entries,
    required this.onSelectDate,
  });

  final LocalDate weekStart;
  final LocalDate selectedDate;
  final List<MealEntry> entries;
  final ValueChanged<LocalDate> onSelectDate;

  static const _dayLabels = ['T2', 'T3', 'T4', 'T5', 'T6', 'T7', 'CN'];

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        children: [
          for (var i = 0; i < 7; i++)
            Expanded(
              child: Builder(
                builder: (context) {
                  final date = weekStart.addDays(i);
                  final isSelected = date == selectedDate;
                  final count = entries.where((e) => e.mealDate == date).length;
                  return InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => onSelectDate(date),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? colorScheme.primaryContainer
                            : Colors.transparent,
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
                                      : colorScheme.onSurfaceVariant,
                                ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${date.day}',
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(
                                  color: isSelected
                                      ? colorScheme.onPrimaryContainer
                                      : null,
                                  fontWeight: isSelected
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

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Bữa ${slot.labelVi}',
                  style: Theme.of(context).textTheme.titleMedium,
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
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              for (final entry in entries)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(entry.snapshot.recipeName),
                  subtitle: Text('${entry.plannedServings} khẩu phần'),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => MealEntryDetailPage(entryId: entry.id),
                      ),
                    );
                  },
                  trailing: entry.canModifyOrDelete
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextButton(
                              onPressed: () =>
                                  ConfirmCookedSheet.show(context, entry),
                              child: const Text('Đã nấu'),
                            ),
                            PopupMenuButton<String>(
                              tooltip: 'Tùy chọn món',
                              onSelected: (action) {
                                if (action == 'servings') {
                                  _editServings(context, ref, entry);
                                } else if (action == 'replace') {
                                  _replaceRecipe(context, ref, entry);
                                } else if (action == 'delete') {
                                  _confirmDelete(context, ref, entry);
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
                        )
                      : entry.cookingStatus ==
                            MealCookingStatus.needsSyncResolution
                      ? FilledButton.tonalIcon(
                          onPressed: () => SyncResolutionSheet.showForMealEntry(
                            context,
                            ref,
                            entry.id,
                          ),
                          icon: const Icon(
                            Icons.sync_problem_outlined,
                            size: 16,
                          ),
                          label: const Text('Cần xử lý đồng bộ'),
                        )
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Chip(
                              avatar: Icon(
                                Icons.check_circle_outline,
                                size: 16,
                              ),
                              label: Text('Đã nấu'),
                            ),
                            TextButton(
                              onPressed: () =>
                                  _confirmUndo(context, ref, entry),
                              child: const Text('Hoàn tác'),
                            ),
                          ],
                        ),
                ),
            if (entries.isNotEmpty) ...[
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerRight,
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
            if (entries.isNotEmpty) ...[
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerRight,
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
    final recipes = await ref.read(recipeRepositoryProvider).listRecipes();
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
    final recipes = await ref.read(recipeRepositoryProvider).listRecipes();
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
    final controller = TextEditingController(
      text: entry.plannedServings.toString(),
    );
    final nextServings = await showDialog<int>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Chỉnh số khẩu phần'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Số khẩu phần',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () {
              final n = int.tryParse(controller.text.trim());
              if (n != null && n > 0) {
                Navigator.pop(dialogContext, n);
              }
            },
            child: const Text('Lưu'),
          ),
        ],
      ),
    );
    controller.dispose();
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
            decoration: const InputDecoration(
              labelText: 'Món ăn',
              border: OutlineInputBorder(),
            ),
            items: widget.recipes
                .map((r) => DropdownMenuItem(value: r.id, child: Text(r.name)))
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
