import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../sync/presentation/sync_controller.dart';
import 'recipe_controller.dart';
import 'recipe_detail_page.dart';
import 'recipe_form_page.dart';

/// Main notebook screen listing, searching, and filtering saved recipes.
class RecipesPage extends ConsumerStatefulWidget {
  const RecipesPage({super.key});

  @override
  ConsumerState<RecipesPage> createState() => _RecipesPageState();
}

class _RecipesPageState extends ConsumerState<RecipesPage> {
  late final TextEditingController _searchController;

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
                const Icon(Icons.error_outline, size: 48),
                const SizedBox(height: 12),
                Text(
                  'Không thể tải sổ tay món ăn: $err',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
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
                              Icons.menu_book_outlined,
                              size: 56,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              'Sổ tay món ăn đang trống',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 8),
                            const Text(
                              'Thêm món ăn cá nhân hoặc lưu món từ AI để dùng cho thực đơn tuần.',
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 16),
                            FilledButton.icon(
                              onPressed: () => _openCreate(context),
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

          final favoriteCount = allRecipes.where((r) => r.isFavorite).length;
          final filtered = filteredAsync.value ?? const [];

          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: TextField(
                  controller: _searchController,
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
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (value) {
                    ref
                        .read(recipeSearchQueryProvider.notifier)
                        .setQuery(value);
                  },
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 4,
                  ),
                  child: FilterChip(
                    selected: favoritesOnly,
                    avatar: Icon(
                      favoritesOnly ? Icons.favorite : Icons.favorite_border,
                      size: 18,
                    ),
                    label: Text('Yêu thích ($favoriteCount)'),
                    onSelected: (selected) {
                      ref
                          .read(recipeFavoritesOnlyProvider.notifier)
                          .setFavoritesOnly(selected);
                    },
                  ),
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
                                          const Text(
                                            'Không tìm thấy món ăn phù hợp.',
                                            textAlign: TextAlign.center,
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
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 88),
                          itemCount: filtered.length,
                          itemBuilder: (context, index) {
                            final recipe = filtered[index];
                            final metaParts = <String>[
                              '${recipe.baseServings} khẩu phần',
                              if (recipe.estimatedMinutes != null)
                                '${recipe.estimatedMinutes} phút',
                              '${recipe.ingredients.length} nguyên liệu',
                            ];
                            if (!recipe.hasCompleteCalculationData) {
                              metaParts.add('Chưa đủ định lượng');
                            }

                            return Card(
                              margin: const EdgeInsets.only(bottom: 8),
                              child: ListTile(
                                title: Text(recipe.name),
                                subtitle: Text(metaParts.join(' · ')),
                                trailing: IconButton(
                                  tooltip: recipe.isFavorite
                                      ? 'Bỏ yêu thích'
                                      : 'Yêu thích',
                                  onPressed: () {
                                    ref
                                        .read(recipeControllerProvider)
                                        .toggleFavorite(
                                          recipe.id,
                                          isFavorite: !recipe.isFavorite,
                                        );
                                  },
                                  icon: Icon(
                                    recipe.isFavorite
                                        ? Icons.favorite
                                        : Icons.favorite_border,
                                    color: recipe.isFavorite
                                        ? Theme.of(context).colorScheme.error
                                        : null,
                                  ),
                                ),
                                onTap: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) =>
                                          RecipeDetailPage(recipeId: recipe.id),
                                    ),
                                  );
                                },
                              ),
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
