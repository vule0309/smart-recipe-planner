import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/recipe.dart';
import 'recipe_controller.dart';
import 'recipe_form_page.dart';

/// Detail view for a saved [Recipe] showing ingredients, steps, and actions.
class RecipeDetailPage extends ConsumerWidget {
  const RecipeDetailPage({required this.recipeId, super.key});

  final String recipeId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recipeAsync = ref.watch(recipeByIdProvider(recipeId));

    return recipeAsync.when(
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (err, _) => Scaffold(
        appBar: AppBar(title: const Text('Chi tiết món ăn')),
        body: Center(child: Text('Không thể tải món ăn: $err')),
      ),
      data: (recipe) {
        if (recipe == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('Chi tiết món ăn')),
            body: const Center(child: Text('Món ăn không còn tồn tại.')),
          );
        }

        final colorScheme = Theme.of(context).colorScheme;
        return Scaffold(
          appBar: AppBar(
            title: Text(recipe.name),
            actions: [
              IconButton(
                tooltip: recipe.isFavorite ? 'Bỏ yêu thích' : 'Yêu thích',
                onPressed: () {
                  ref
                      .read(recipeControllerProvider)
                      .toggleFavorite(
                        recipe.id,
                        isFavorite: !recipe.isFavorite,
                      );
                },
                icon: Icon(
                  recipe.isFavorite ? Icons.favorite : Icons.favorite_border,
                  color: recipe.isFavorite ? colorScheme.error : null,
                ),
              ),
              IconButton(
                tooltip: 'Chỉnh sửa',
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => RecipeFormPage(existingRecipe: recipe),
                    ),
                  );
                },
                icon: const Icon(Icons.edit_outlined),
              ),
              IconButton(
                tooltip: 'Xóa món',
                onPressed: () => _confirmDelete(context, ref, recipe),
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  Chip(
                    avatar: const Icon(Icons.people_outline, size: 18),
                    label: Text('${recipe.baseServings} khẩu phần'),
                  ),
                  if (recipe.estimatedMinutes != null)
                    Chip(
                      avatar: const Icon(Icons.schedule, size: 18),
                      label: Text('${recipe.estimatedMinutes} phút'),
                    ),
                  Chip(
                    label: Text(
                      recipe.source == RecipeSource.ai
                          ? 'Gợi ý từ AI'
                          : 'Tự thêm',
                    ),
                  ),
                ],
              ),
              if (!recipe.hasCompleteCalculationData) ...[
                const SizedBox(height: 12),
                Card(
                  color: colorScheme.errorContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        Icon(
                          Icons.warning_amber_rounded,
                          color: colorScheme.onErrorContainer,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Món ăn có nguyên liệu bắt buộc chưa đủ định lượng chuẩn — cần bổ sung để kiểm tra nguyên liệu và trừ kho chính xác.',
                            style: TextStyle(
                              color: colorScheme.onErrorContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Text(
                'Nguyên liệu',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              if (recipe.ingredients.isEmpty)
                const Text(
                  'Chưa có dữ liệu nguyên liệu. Hãy kiểm tra đồng bộ hoặc bổ sung trong phần sửa món.',
                ),
              for (final item in recipe.ingredients)
                Card(
                  margin: const EdgeInsets.only(bottom: 6),
                  child: ListTile(
                    title: Text(item.displayName),
                    subtitle: item.isOptional
                        ? const Text('Tùy chọn')
                        : (!item.isQuantifiedAndStandardized
                              ? const Text('Chưa đủ định lượng chuẩn')
                              : null),
                    trailing: Text(
                      item.quantity?.formatDisplay() ??
                          (item.note ?? 'Chưa có định lượng'),
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              Text('Cách nấu', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              if (recipe.steps.isEmpty)
                const Text(
                  'Chưa có dữ liệu cách nấu. Hãy kiểm tra đồng bộ hoặc bổ sung trong phần sửa món.',
                ),
              for (final step in recipe.steps)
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

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    Recipe recipe,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Xóa món ăn?'),
        content: Text('Xóa "${recipe.name}" khỏi sổ tay món ăn?'),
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
        .read(recipeControllerProvider)
        .deleteRecipe(recipe.id);
    if (!context.mounted) return;
    result.when(
      success: (_) => Navigator.of(context).pop(),
      failure: (err) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(err.message)));
      },
    );
  }
}
