import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/local_date.dart';
import '../../sync/presentation/sync_controller.dart';
import '../domain/pantry_lot.dart';
import '../domain/pantry_summary.dart';
import 'pantry_controller.dart';
import 'pantry_ingredient_detail_page.dart';
import 'widgets/pantry_lot_form_sheet.dart';

/// Main pantry screen listing ingredients with aggregated quantities,
/// expiry classification badges, and expiry filters.
class PantryPage extends ConsumerWidget {
  const PantryPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summariesAsync = ref.watch(pantrySummariesProvider);
    final activeFilter = ref.watch(pantryFilterProvider);
    final warningDays = ref.watch(expiryWarningDaysProvider);
    final today = LocalDate.today();

    return Scaffold(
      appBar: AppBar(title: const Text('Kho nguyên liệu')),
      body: summariesAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline, size: 48),
                const SizedBox(height: 12),
                Text(
                  'Không thể tải kho nguyên liệu: $err',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () => ref.invalidate(pantryStarterInitProvider),
                  child: const Text('Thử lại'),
                ),
              ],
            ),
          ),
        ),
        data: (summaries) {
          if (summaries.isEmpty) {
            return RefreshIndicator(
              onRefresh: () =>
                  ref.read(syncControllerProvider.notifier).syncNow(),
              child: LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight,
                    ),
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.kitchen_outlined,
                              size: 56,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              'Kho nguyên liệu đang trống',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 8),
                            const Text(
                              'Thêm nguyên liệu đang có để AI gợi ý món và kiểm tra thực đơn.',
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 16),
                            FilledButton.icon(
                              onPressed: () => PantryLotFormSheet.show(context),
                              icon: const Icon(Icons.add),
                              label: const Text('Thêm lô đầu tiên'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }

          final filtered = summaries
              .where(
                (s) => s.matchesFilter(
                  activeFilter,
                  today,
                  warningDays: warningDays,
                ),
              )
              .toList(growable: false);

          return Column(
            children: [
              _FilterBar(
                summaries: summaries,
                activeFilter: activeFilter,
                today: today,
                warningDays: warningDays,
                onSelected: (filter) =>
                    ref.read(pantryFilterProvider.notifier).setFilter(filter),
              ),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: () =>
                      ref.read(syncControllerProvider.notifier).syncNow(),
                  child: filtered.isEmpty
                      ? LayoutBuilder(
                          builder: (context, constraints) => SingleChildScrollView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                minHeight: constraints.maxHeight,
                              ),
                              child: Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        'Không có nguyên liệu nào thuộc mục "${activeFilter.labelVi}".',
                                        textAlign: TextAlign.center,
                                      ),
                                      const SizedBox(height: 12),
                                      TextButton(
                                        onPressed: () => ref
                                            .read(pantryFilterProvider.notifier)
                                            .setFilter(PantryFilter.all),
                                        child: const Text('Xem tất cả'),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        )
                      : ListView.builder(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 88),
                          itemCount: filtered.length,
                          itemBuilder: (context, index) {
                            final summary = filtered[index];
                            return _IngredientSummaryCard(
                              summary: summary,
                              today: today,
                              warningDays: warningDays,
                            );
                          },
                        ),
                ),
              ),
            ],
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => PantryLotFormSheet.show(context),
        icon: const Icon(Icons.add),
        label: const Text('Thêm lô'),
      ),
    );
  }
}

class _FilterBar extends StatelessWidget {
  const _FilterBar({
    required this.summaries,
    required this.activeFilter,
    required this.today,
    required this.warningDays,
    required this.onSelected,
  });

  final List<IngredientPantrySummary> summaries;
  final PantryFilter activeFilter;
  final LocalDate today;
  final int warningDays;
  final ValueChanged<PantryFilter> onSelected;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final filter in PantryFilter.values)
              FilterChip(
                selected: filter == activeFilter,
                label: Text(
                  '${filter.labelVi} (${summaries.where((s) => s.matchesFilter(filter, today, warningDays: warningDays)).length})',
                ),
                onSelected: (_) => onSelected(filter),
              ),
          ],
        ),
      ),
    );
  }
}

class _IngredientSummaryCard extends StatelessWidget {
  const _IngredientSummaryCard({
    required this.summary,
    required this.today,
    required this.warningDays,
  });

  final IngredientPantrySummary summary;
  final LocalDate today;
  final int warningDays;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final hasExpired = summary.hasExpiredOn(today);
    final hasExpiringSoon = summary.hasExpiringSoonOn(
      today,
      warningDays: warningDays,
    );
    final expiryLabel = summary.nearestExpiry == null
        ? 'Chưa có thông tin hạn dùng'
        : 'Hạn gần nhất: ${_formatDateVi(summary.nearestExpiry!)}';

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        title: Row(
          children: [
            Expanded(child: Text(summary.ingredient.name)),
            if (hasExpired)
              _StatusTag(
                label: 'Hết hạn',
                backgroundColor: colorScheme.errorContainer,
                foregroundColor: colorScheme.onErrorContainer,
              )
            else if (hasExpiringSoon)
              _StatusTag(
                label: 'Sắp hết hạn',
                backgroundColor: colorScheme.tertiaryContainer,
                foregroundColor: colorScheme.onTertiaryContainer,
              ),
          ],
        ),
        subtitle: Text('${summary.lotCount} lô · $expiryLabel'),
        trailing: Text(
          summary.totalQuantity.formatDisplay(),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => PantryIngredientDetailPage(
                ingredientId: summary.ingredient.id,
              ),
            ),
          );
        },
      ),
    );
  }

  String _formatDateVi(LocalDate date) {
    final d = date.day.toString().padLeft(2, '0');
    final m = date.month.toString().padLeft(2, '0');
    return '$d/$m/${date.year}';
  }
}

class _StatusTag extends StatelessWidget {
  const _StatusTag({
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
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: foregroundColor, fontWeight: FontWeight.w600),
      ),
    );
  }
}
