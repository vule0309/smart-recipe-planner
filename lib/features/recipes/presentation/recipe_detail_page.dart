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
        appBar: AppBar(title: const Text('Chi tiết món')),
        body: Center(child: Text('Không thể tải món ăn: $err')),
      ),
      data: (recipe) {
        if (recipe == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('Chi tiết món')),
            body: const Center(child: Text('Món ăn không còn tồn tại.')),
          );
        }

        final theme = Theme.of(context);
        final colorScheme = theme.colorScheme;
        final textTheme = theme.textTheme;
        final isAi = recipe.source == RecipeSource.ai;

        return Scaffold(
          appBar: AppBar(
            title: const Text('Chi tiết món'),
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
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        recipe.name,
                        style: textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _DetailMetaBadge(
                            icon: Icons.people_outline,
                            label: '${recipe.baseServings} khẩu phần',
                          ),
                          if (recipe.estimatedMinutes != null)
                            _DetailMetaBadge(
                              icon: Icons.schedule,
                              label: '${recipe.estimatedMinutes} phút',
                            ),
                          _DetailMetaBadge(
                            icon: isAi
                                ? Icons.auto_awesome_outlined
                                : Icons.edit_note_outlined,
                            label: isAi ? 'Gợi ý từ AI' : 'Tự thêm',
                            backgroundColor: isAi
                                ? colorScheme.secondaryContainer
                                : null,
                            foregroundColor: isAi
                                ? colorScheme.onSecondaryContainer
                                : null,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              if (!recipe.hasCompleteCalculationData) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        color: colorScheme.onErrorContainer,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Món ăn có nguyên liệu bắt buộc chưa đủ định lượng chuẩn — cần bổ sung để kiểm tra nguyên liệu và trừ kho chính xác.',
                          style: textTheme.bodySmall?.copyWith(
                            color: colorScheme.onErrorContainer,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 20),
              Row(
                children: [
                  Text(
                    'Nguyên liệu',
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '(${recipe.ingredients.length})',
                    style: textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (recipe.ingredients.isEmpty)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      'Chưa có dữ liệu nguyên liệu. Hãy kiểm tra đồng bộ hoặc bổ sung trong phần sửa món.',
                    ),
                  ),
                )
              else
                Card(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 6,
                    ),
                    child: Column(
                      children: [
                        for (var i = 0; i < recipe.ingredients.length; i++) ...[
                          if (i > 0) const Divider(height: 1),
                          _IngredientRow(item: recipe.ingredients[i]),
                        ],
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Text(
                    'Cách nấu',
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '(${recipe.steps.length} bước)',
                    style: textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (recipe.steps.isEmpty)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      'Chưa có dữ liệu cách nấu. Hãy kiểm tra đồng bộ hoặc bổ sung trong phần sửa món.',
                    ),
                  ),
                )
              else
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        for (var i = 0; i < recipe.steps.length; i++) ...[
                          if (i > 0) const SizedBox(height: 14),
                          _StepRow(step: recipe.steps[i]),
                        ],
                      ],
                    ),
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

class _DetailMetaBadge extends StatelessWidget {
  const _DetailMetaBadge({
    required this.icon,
    required this.label,
    this.backgroundColor,
    this.foregroundColor,
  });

  final IconData icon;
  final String label;
  final Color? backgroundColor;
  final Color? foregroundColor;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final bg = backgroundColor ?? colorScheme.surfaceContainerLow;
    final fg = foregroundColor ?? colorScheme.onSurface;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: backgroundColor == null
            ? Border.all(
                color: colorScheme.outlineVariant.withValues(alpha: 0.7),
              )
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 15,
            color: foregroundColor ?? colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: textTheme.labelMedium?.copyWith(
              color: fg,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _IngredientRow extends StatelessWidget {
  const _IngredientRow({required this.item});

  final RecipeIngredient item;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final needsAttention =
        !item.isOptional && !item.isQuantifiedAndStandardized;
    final qtyText =
        item.quantity?.formatDisplay() ?? (item.note ?? 'Chưa có định lượng');

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: Row(
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: needsAttention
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
                  item.displayName,
                  style: textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (item.isOptional)
                  Text(
                    'Tùy chọn',
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  )
                else if (needsAttention)
                  Text(
                    'Chưa đủ định lượng chuẩn',
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            qtyText,
            style: textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: needsAttention ? colorScheme.error : colorScheme.onSurface,
            ),
          ),
        ],
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({required this.step});

  final RecipeStep step;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: colorScheme.primaryContainer,
            shape: BoxShape.circle,
          ),
          child: Text(
            '${step.stepNumber}',
            style: textTheme.labelMedium?.copyWith(
              color: colorScheme.onPrimaryContainer,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              step.instruction,
              style: textTheme.bodyMedium?.copyWith(height: 1.45),
            ),
          ),
        ),
      ],
    );
  }
}
