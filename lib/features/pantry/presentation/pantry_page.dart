import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/local_date.dart';
import '../../sync/presentation/sync_controller.dart';
import '../domain/pantry_lot.dart';
import '../domain/pantry_summary.dart';
import 'pantry_controller.dart';
import 'pantry_ingredient_detail_page.dart';
import 'widgets/pantry_lot_form_sheet.dart';

/// Main pantry screen listing ingredients with quick search,
/// horizontal expiry filter chips, summary strip, and status cards.
class PantryPage extends ConsumerStatefulWidget {
  const PantryPage({super.key});

  @override
  ConsumerState<PantryPage> createState() => _PantryPageState();
}

class _PantryPageState extends ConsumerState<PantryPage> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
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
                Icon(
                  Icons.error_outline,
                  size: 48,
                  color: Theme.of(context).colorScheme.error,
                ),
                const SizedBox(height: 12),
                Text(
                  'Không thể tải kho nguyên liệu: $err',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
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
            return _EmptyPantryView(
              onRefresh: () =>
                  ref.read(syncControllerProvider.notifier).syncNow(),
              onAddFirst: () => PantryLotFormSheet.show(context),
            );
          }

          final normalizedQuery = _searchQuery.trim().toLowerCase();
          final filtered = summaries
              .where((s) {
                if (!s.matchesFilter(
                  activeFilter,
                  today,
                  warningDays: warningDays,
                )) {
                  return false;
                }
                if (normalizedQuery.isEmpty) return true;
                return s.ingredient.name.toLowerCase().contains(
                  normalizedQuery,
                );
              })
              .toList(growable: false);

          final expiredCount = summaries
              .where((s) => s.hasExpiredOn(today))
              .length;
          final expiringSoonCount = summaries
              .where(
                (s) =>
                    !s.hasExpiredOn(today) &&
                    s.hasExpiringSoonOn(today, warningDays: warningDays),
              )
              .length;

          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: TextField(
                  controller: _searchController,
                  textInputAction: TextInputAction.search,
                  onChanged: (value) => setState(() => _searchQuery = value),
                  decoration: InputDecoration(
                    hintText: 'Tìm nguyên liệu trong kho...',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _searchQuery.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Xóa tìm kiếm',
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
                            },
                            icon: const Icon(Icons.close),
                          ),
                  ),
                ),
              ),
              _HorizontalFilterBar(
                summaries: summaries,
                activeFilter: activeFilter,
                today: today,
                warningDays: warningDays,
                onSelected: (filter) =>
                    ref.read(pantryFilterProvider.notifier).setFilter(filter),
              ),
              if (activeFilter == PantryFilter.all &&
                  normalizedQuery.isEmpty &&
                  (expiredCount > 0 || expiringSoonCount > 0))
                _ExpiryAlertStrip(
                  expiredCount: expiredCount,
                  expiringSoonCount: expiringSoonCount,
                  onTapExpired: expiredCount > 0
                      ? () => ref
                            .read(pantryFilterProvider.notifier)
                            .setFilter(PantryFilter.expired)
                      : null,
                  onTapExpiringSoon: expiringSoonCount > 0
                      ? () => ref
                            .read(pantryFilterProvider.notifier)
                            .setFilter(PantryFilter.expiringSoon)
                      : null,
                ),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: () =>
                      ref.read(syncControllerProvider.notifier).syncNow(),
                  child: filtered.isEmpty
                      ? _EmptyFilterResultView(
                          activeFilter: activeFilter,
                          hasSearchQuery: normalizedQuery.isNotEmpty,
                          onReset: () {
                            if (normalizedQuery.isNotEmpty) {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
                            }
                            ref
                                .read(pantryFilterProvider.notifier)
                                .setFilter(PantryFilter.all);
                          },
                        )
                      : ListView.builder(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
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

class _EmptyPantryView extends StatelessWidget {
  const _EmptyPantryView({required this.onRefresh, required this.onAddFirst});

  final Future<void> Function() onRefresh;
  final VoidCallback onAddFirst;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return RefreshIndicator(
      onRefresh: onRefresh,
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 72,
                      height: 72,
                      decoration: BoxDecoration(
                        color: colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Icon(
                        Icons.kitchen_outlined,
                        size: 36,
                        color: colorScheme.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Kho nguyên liệu đang trống',
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Thêm nguyên liệu đang có để AI gợi ý món và kiểm tra thực đơn.',
                      style: textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      onPressed: onAddFirst,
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
}

class _EmptyFilterResultView extends StatelessWidget {
  const _EmptyFilterResultView({
    required this.activeFilter,
    required this.hasSearchQuery,
    required this.onReset,
  });

  final PantryFilter activeFilter;
  final bool hasSearchQuery;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final message = hasSearchQuery
        ? 'Không tìm thấy nguyên liệu phù hợp.'
        : 'Không có nguyên liệu nào thuộc mục "${activeFilter.labelVi}".';

    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.inventory_2_outlined,
                    size: 40,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(height: 12),
                  Text(message, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: onReset,
                    child: const Text('Xem tất cả'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HorizontalFilterBar extends StatelessWidget {
  const _HorizontalFilterBar({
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
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: PantryFilter.values.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final filter = PantryFilter.values[index];
          final count = summaries
              .where(
                (s) => s.matchesFilter(filter, today, warningDays: warningDays),
              )
              .length;
          return FilterChip(
            selected: filter == activeFilter,
            showCheckmark: false,
            label: Text('${filter.labelVi} ($count)'),
            onSelected: (_) => onSelected(filter),
          );
        },
      ),
    );
  }
}

class _ExpiryAlertStrip extends StatelessWidget {
  const _ExpiryAlertStrip({
    required this.expiredCount,
    required this.expiringSoonCount,
    this.onTapExpired,
    this.onTapExpiringSoon,
  });

  final int expiredCount;
  final int expiringSoonCount;
  final VoidCallback? onTapExpired;
  final VoidCallback? onTapExpiringSoon;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isError = expiredCount > 0;
    final bgColor = isError
        ? colorScheme.errorContainer.withValues(alpha: 0.65)
        : colorScheme.tertiaryContainer.withValues(alpha: 0.65);
    final fgColor = isError
        ? colorScheme.onErrorContainer
        : colorScheme.onTertiaryContainer;

    final parts = <String>[];
    if (expiredCount > 0) parts.add('$expiredCount đã hết hạn');
    if (expiringSoonCount > 0) parts.add('$expiringSoonCount sắp hết hạn');

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
      child: Material(
        color: bgColor,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTapExpired ?? onTapExpiringSoon,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(
                  isError
                      ? Icons.warning_amber_rounded
                      : Icons.schedule_rounded,
                  size: 18,
                  color: fgColor,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    parts.join(' · '),
                    style: textTheme.bodySmall?.copyWith(
                      color: fgColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  'Xem',
                  style: textTheme.labelMedium?.copyWith(
                    color: fgColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 2),
                Icon(Icons.chevron_right, size: 18, color: fgColor),
              ],
            ),
          ),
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
    final textTheme = Theme.of(context).textTheme;
    final hasExpired = summary.hasExpiredOn(today);
    final hasExpiringSoon = summary.hasExpiringSoonOn(
      today,
      warningDays: warningDays,
    );

    final Color avatarBg;
    final Color avatarFg;
    if (hasExpired) {
      avatarBg = colorScheme.errorContainer;
      avatarFg = colorScheme.onErrorContainer;
    } else if (hasExpiringSoon) {
      avatarBg = colorScheme.tertiaryContainer;
      avatarFg = colorScheme.onTertiaryContainer;
    } else {
      avatarBg = colorScheme.secondaryContainer;
      avatarFg = colorScheme.onSecondaryContainer;
    }

    final name = summary.ingredient.name.trim();
    final initial = name.isEmpty ? '?' : name.substring(0, 1).toUpperCase();

    final String expiryLabel;
    final Color expiryColor;
    if (summary.nearestExpiry == null) {
      expiryLabel = 'Chưa có thông tin hạn dùng';
      expiryColor = colorScheme.onSurfaceVariant;
    } else {
      final dateStr = _formatDateVi(summary.nearestExpiry!);
      final days = today.daysUntil(summary.nearestExpiry!);
      if (days < 0) {
        expiryLabel = 'Hạn $dateStr (đã quá hạn)';
        expiryColor = colorScheme.error;
      } else if (days == 0) {
        expiryLabel = 'Hết hạn hôm nay ($dateStr)';
        expiryColor = colorScheme.tertiary;
      } else if (days <= warningDays) {
        expiryLabel = 'Còn $days ngày ($dateStr)';
        expiryColor = colorScheme.tertiary;
      } else {
        expiryLabel = 'Hạn gần nhất: $dateStr';
        expiryColor = colorScheme.onSurfaceVariant;
      }
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => PantryIngredientDetailPage(
                  ingredientId: summary.ingredient.id,
                ),
              ),
            );
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: avatarBg,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    initial,
                    style: textTheme.titleMedium?.copyWith(
                      color: avatarFg,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              summary.ingredient.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (hasExpired) ...[
                            const SizedBox(width: 8),
                            _StatusTag(
                              label: 'Hết hạn',
                              backgroundColor: colorScheme.errorContainer,
                              foregroundColor: colorScheme.onErrorContainer,
                            ),
                          ] else if (hasExpiringSoon) ...[
                            const SizedBox(width: 8),
                            _StatusTag(
                              label: 'Sắp hết hạn',
                              backgroundColor: colorScheme.tertiaryContainer,
                              foregroundColor: colorScheme.onTertiaryContainer,
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${summary.lotCount} lô · $expiryLabel',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall?.copyWith(
                          color: expiryColor,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    summary.totalQuantity.formatDisplay(),
                    style: textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 2),
                Icon(
                  Icons.chevron_right,
                  size: 20,
                  color: colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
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
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: foregroundColor, fontWeight: FontWeight.w700),
      ),
    );
  }
}
