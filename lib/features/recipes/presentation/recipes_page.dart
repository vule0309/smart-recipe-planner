import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../sync/presentation/sync_controller.dart';
import '../domain/recipe.dart';
import 'recipe_controller.dart';
import 'recipe_detail_page.dart';
import 'recipe_form_page.dart';

enum _RecipeSourceFilter { all, ai, manual }

/// Main notebook screen listing, searching, and filtering saved recipes.
class RecipesPage extends ConsumerStatefulWidget {
  const RecipesPage({super.key});

  @override
  ConsumerState<RecipesPage> createState() => _RecipesPageState();
}

class _RecipesPageState extends ConsumerState<RecipesPage> {
  late final TextEditingController _searchController;
  _RecipeSourceFilter _sourceFilter = _RecipeSourceFilter.all;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController(
      text: ref.read(recipeSearchQueryProvider),
    );
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final allRecipesAsync = ref.watch(recipesListProvider);
    final filteredAsync = ref.watch(filteredRecipesProvider);
    final query = ref.watch(recipeSearchQueryProvider);
    final favoritesOnly = ref.watch(recipeFavoritesOnlyProvider);
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Sổ tay món ăn')),
      body: allRecipesAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline, size: 48, color: colorScheme.error),
                const SizedBox(height: 12),
                Text(
                  'Không thể tải sổ tay món ăn: $err',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () => ref.invalidate(recipesListProvider),
                  child: const Text('Thử lại'),
                ),
              ],
            ),
          ),
        ),
        data: (allRecipes) {
          if (allRecipes.isEmpty) {
            return _EmptyNotebookView(
              onRefresh: () =>
                  ref.read(syncControllerProvider.notifier).syncNow(),
              onCreateFirst: () => _openCreate(context),
            );
          }

          final favoriteCount = allRecipes.where((r) => r.isFavorite).length;
          final aiCount = allRecipes
              .where((r) => r.source == RecipeSource.ai)
              .length;
          final manualCount = allRecipes
              .where((r) => r.source == RecipeSource.manual)
              .length;

          final baseFiltered = filteredAsync.value ?? const <Recipe>[];
          final filtered = baseFiltered
              .where(
                (r) => switch (_sourceFilter) {
                  _RecipeSourceFilter.all => true,
                  _RecipeSourceFilter.ai => r.source == RecipeSource.ai,
                  _RecipeSourceFilter.manual => r.source == RecipeSource.manual,
                },
              )
              .toList(growable: false);

          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: TextField(
                  controller: _searchController,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Tìm theo tên món hoặc nguyên liệu...',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Xóa từ khóa',
                            onPressed: () {
                              _searchController.clear();
                              ref
                                  .read(recipeSearchQueryProvider.notifier)
                                  .setQuery('');
                            },
                            icon: const Icon(Icons.clear),
                          ),
                  ),
                  onChanged: (value) {
                    ref
                        .read(recipeSearchQueryProvider.notifier)
                        .setQuery(value);
                  },
                ),
              ),
              SizedBox(
                height: 44,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    FilterChip(
                      selected: favoritesOnly,
                      showCheckmark: false,
                      avatar: Icon(
                        favoritesOnly ? Icons.favorite : Icons.favorite_border,
                        size: 18,
                        color: favoritesOnly ? colorScheme.error : null,
                      ),
                      label: Text('Yêu thích ($favoriteCount)'),
                      onSelected: (selected) {
                        ref
                            .read(recipeFavoritesOnlyProvider.notifier)
                            .setFavoritesOnly(selected);
                      },
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      selected: _sourceFilter == _RecipeSourceFilter.all,
                      showCheckmark: false,
                      label: Text('Tất cả (${allRecipes.length})'),
                      onSelected: (_) => setState(
                        () => _sourceFilter = _RecipeSourceFilter.all,
                      ),
                    ),
                    if (aiCount > 0) ...[
                      const SizedBox(width: 8),
                      ChoiceChip(
                        selected: _sourceFilter == _RecipeSourceFilter.ai,
                        showCheckmark: false,
                        label: Text('Gợi ý AI ($aiCount)'),
                        onSelected: (_) => setState(
                          () => _sourceFilter =
                              _sourceFilter == _RecipeSourceFilter.ai
                              ? _RecipeSourceFilter.all
                              : _RecipeSourceFilter.ai,
                        ),
                      ),
                    ],
                    if (manualCount > 0 && aiCount > 0) ...[
                      const SizedBox(width: 8),
                      ChoiceChip(
                        selected: _sourceFilter == _RecipeSourceFilter.manual,
                        showCheckmark: false,
                        label: Text('Tự thêm ($manualCount)'),
                        onSelected: (_) => setState(
                          () => _sourceFilter =
                              _sourceFilter == _RecipeSourceFilter.manual
                              ? _RecipeSourceFilter.all
                              : _RecipeSourceFilter.manual,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: () =>
                      ref.read(syncControllerProvider.notifier).syncNow(),
                  child: filtered.isEmpty
                      ? LayoutBuilder(
                          builder: (context, constraints) =>
                              SingleChildScrollView(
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
                                            Icons.menu_book_outlined,
                                            size: 40,
                                            color: colorScheme.onSurfaceVariant,
                                          ),
                                          const SizedBox(height: 12),
                                          Text(
                                            'Không tìm thấy món ăn phù hợp.',
                                            textAlign: TextAlign.center,
                                            style: textTheme.bodyMedium,
                                          ),
                                          const SizedBox(height: 12),
                                          TextButton(
                                            onPressed: () {
                                              _searchController.clear();
                                              ref
                                                  .read(
                                                    recipeSearchQueryProvider
                                                        .notifier,
                                                  )
                                                  .setQuery('');
                                              ref
                                                  .read(
                                                    recipeFavoritesOnlyProvider
                                                        .notifier,
                                                  )
                                                  .setFavoritesOnly(false);
                                              setState(
                                                () => _sourceFilter =
                                                    _RecipeSourceFilter.all,
                                              );
                                            },
                                            child: const Text('Xóa bộ lọc'),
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
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                          itemCount: filtered.length,
                          itemBuilder: (context, index) {
                            final recipe = filtered[index];
                            return _RecipeCard(
                              recipe: recipe,
                              onToggleFavorite: () {
                                ref
                                    .read(recipeControllerProvider)
                                    .toggleFavorite(
                                      recipe.id,
                                      isFavorite: !recipe.isFavorite,
                                    );
                              },
                              onTap: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) =>
                                        RecipeDetailPage(recipeId: recipe.id),
                                  ),
                                );
                              },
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
        onPressed: () => _openCreate(context),
        icon: const Icon(Icons.add),
        label: const Text('Thêm món'),
      ),
    );
  }

  void _openCreate(BuildContext context) {
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const RecipeFormPage()));
  }
}

class _EmptyNotebookView extends StatelessWidget {
  const _EmptyNotebookView({
    required this.onRefresh,
    required this.onCreateFirst,
  });

  final Future<void> Function() onRefresh;
  final VoidCallback onCreateFirst;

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
                        Icons.menu_book_outlined,
                        size: 36,
                        color: colorScheme.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Sổ tay món ăn đang trống',
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Thêm món ăn cá nhân hoặc lưu món từ AI để dùng cho thực đơn tuần.',
                      style: textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      onPressed: onCreateFirst,
                      icon: const Icon(Icons.add),
                      label: const Text('Thêm món đầu tiên'),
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

class _RecipeCard extends StatelessWidget {
  const _RecipeCard({
    required this.recipe,
    required this.onToggleFavorite,
    required this.onTap,
  });

  final Recipe recipe;
  final VoidCallback onToggleFavorite;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isAi = recipe.source == RecipeSource.ai;
    final trimmedName = recipe.name.trim();
    final initial = trimmedName.isEmpty
        ? '?'
        : trimmedName.substring(0, 1).toUpperCase();

    final metaParts = <String>[
      '${recipe.baseServings} khẩu phần',
      if (recipe.estimatedMinutes != null) '${recipe.estimatedMinutes} phút',
      '${recipe.ingredients.length} nguyên liệu',
    ];

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
            child: Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: isAi
                        ? colorScheme.secondaryContainer
                        : colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    initial,
                    style: textTheme.titleMedium?.copyWith(
                      color: isAi
                          ? colorScheme.onSecondaryContainer
                          : colorScheme.onPrimaryContainer,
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
                              recipe.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (isAi) ...[
                            const SizedBox(width: 6),
                            _RecipeTag(
                              label: 'AI',
                              backgroundColor: colorScheme.secondaryContainer,
                              foregroundColor: colorScheme.onSecondaryContainer,
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        metaParts.join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      if (!recipe.hasCompleteCalculationData) ...[
                        const SizedBox(height: 6),
                        _RecipeTag(
                          label: 'Chưa đủ định lượng',
                          backgroundColor: colorScheme.errorContainer,
                          foregroundColor: colorScheme.onErrorContainer,
                        ),
                      ],
                    ],
                  ),
                ),
                IconButton(
                  tooltip: recipe.isFavorite ? 'Bỏ yêu thích' : 'Yêu thích',
                  onPressed: onToggleFavorite,
                  icon: Icon(
                    recipe.isFavorite ? Icons.favorite : Icons.favorite_border,
                    color: recipe.isFavorite
                        ? colorScheme.error
                        : colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RecipeTag extends StatelessWidget {
  const _RecipeTag({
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
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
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
