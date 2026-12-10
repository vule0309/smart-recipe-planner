import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/meal_entry.dart';
import 'meal_plan_controller.dart';

/// Displays the immutable recipe snapshot stored inside a [MealEntry],
/// including ingredient quantities scaled to [MealEntry.plannedServings].
class MealEntryDetailPage extends ConsumerWidget {
  const MealEntryDetailPage({required this.entryId, super.key});

  final String entryId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entryAsync = ref.watch(mealEntryByIdProvider(entryId));

    return entryAsync.when(
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (err, _) => Scaffold(
        appBar: AppBar(title: const Text('Chi tiết món trong bữa')),
        body: Center(child: Text('Không thể tải chi tiết: $err')),
      ),
      data: (entry) {
        if (entry == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('Chi tiết món trong bữa')),
            body: const Center(child: Text('Món không còn trong thực đơn.')),
          );
        }

        final snapshot = entry.snapshot;
        return Scaffold(
          appBar: AppBar(title: Text(snapshot.recipeName)),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  Chip(
                    avatar: const Icon(Icons.restaurant_outlined, size: 18),
                    label: Text('Bữa ${entry.mealSlot.labelVi}'),
                  ),
                  Chip(
                    avatar: const Icon(Icons.people_outline, size: 18),
                    label: Text(
                      '${entry.plannedServings} khẩu phần (gốc ${snapshot.baseServings})',
                    ),
                  ),
                  if (snapshot.estimatedMinutes != null)
                    Chip(
                      avatar: const Icon(Icons.schedule, size: 18),
                      label: Text('${snapshot.estimatedMinutes} phút'),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                'Nguyên liệu (theo ${entry.plannedServings} khẩu phần)',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              for (final item in snapshot.ingredients)
                _SnapshotIngredientTile(
                  item: item,
                  baseServings: snapshot.baseServings,
                  targetServings: entry.plannedServings,
                ),
              const SizedBox(height: 16),
              Text(
                'Cách nấu (bản lưu trong lịch)',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              for (final step in snapshot.steps)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: CircleAvatar(child: Text('${step.stepNumber}')),
                    title: Text(step.instruction),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _SnapshotIngredientTile extends StatelessWidget {
  const _SnapshotIngredientTile({
    required this.item,
    required this.baseServings,
    required this.targetServings,
  });

  final MealIngredientSnapshot item;
  final int baseServings;
  final int targetServings;

  @override
  Widget build(BuildContext context) {
    final scaledQty = item.baseQuantity?.scaleByServings(
      baseServings: baseServings,
      targetServings: targetServings,
    );

    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      child: ListTile(
        title: Text(item.displayName),
        subtitle: item.isOptional ? const Text('Tùy chọn') : null,
        trailing: Text(
          scaledQty?.formatDisplay() ?? (item.note ?? 'Chưa có định lượng'),
        ),
      ),
    );
  }
}
