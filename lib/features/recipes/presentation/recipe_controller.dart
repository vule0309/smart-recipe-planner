import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/errors/result.dart';
import '../../pantry/presentation/pantry_controller.dart';
import '../data/drift_recipe_repository.dart';
import '../domain/recipe.dart';
import '../domain/recipe_repository.dart';

/// Streams all saved recipes for the active owner.
final recipesListProvider = StreamProvider<List<Recipe>>((ref) async* {
  await ref.watch(pantryStarterInitProvider.future);
  yield* ref.read(recipeRepositoryProvider).watchRecipes();
});

/// Active search query for filtering the recipe notebook by name or ingredient.
class RecipeSearchQueryNotifier extends Notifier<String> {
  @override
  String build() => '';

  void setQuery(String query) => state = query;
}

final recipeSearchQueryProvider =
    NotifierProvider<RecipeSearchQueryNotifier, String>(
      RecipeSearchQueryNotifier.new,
    );

/// Whether the recipe notebook is filtered to favorite recipes only.
class RecipeFavoritesOnlyNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void toggle() => state = !state;

  void setFavoritesOnly(bool value) => state = value;
}

final recipeFavoritesOnlyProvider =
    NotifierProvider<RecipeFavoritesOnlyNotifier, bool>(
      RecipeFavoritesOnlyNotifier.new,
    );

/// Applies search query (name/ingredient) and favorites filter to [recipesListProvider].
final filteredRecipesProvider = Provider<AsyncValue<List<Recipe>>>((ref) {
  final recipesAsync = ref.watch(recipesListProvider);
  final query = ref.watch(recipeSearchQueryProvider).trim().toLowerCase();
  final favoritesOnly = ref.watch(recipeFavoritesOnlyProvider);

  return recipesAsync.whenData((recipes) {
    return recipes
        .where((recipe) {
          if (favoritesOnly && !recipe.isFavorite) return false;
          if (query.isEmpty) return true;
          if (recipe.name.toLowerCase().contains(query)) return true;
          return recipe.ingredients.any(
            (item) => item.displayName.toLowerCase().contains(query),
          );
        })
        .toList(growable: false);
  });
});

/// Finds a single recipe by ID reactively from [recipesListProvider].
final recipeByIdProvider = Provider.family<AsyncValue<Recipe?>, String>((
  ref,
  recipeId,
) {
  final recipesAsync = ref.watch(recipesListProvider);
  return recipesAsync.whenData((recipes) {
    for (final recipe in recipes) {
      if (recipe.id == recipeId) return recipe;
    }
    return null;
  });
});

/// Presentation controller delegating recipe mutations to [RecipeRepository].
class RecipeController {
  RecipeController(this._repository);

  final RecipeRepository _repository;

  Future<List<Recipe>> listRecipes() => _repository.listRecipes();

  Future<Result<Recipe>> createRecipe(RecipeDraft draft) async {
    try {
      final created = await _repository.createRecipe(draft);
      return Success(created);
    } on AppFailure catch (e) {
      return FailureResult(e);
    } catch (e) {
      return FailureResult(StorageFailure('Không thể lưu món ăn: $e'));
    }
  }

  Future<Result<Recipe>> updateRecipe(
    String recipeId,
    RecipeDraft draft,
  ) async {
    try {
      final updated = await _repository.updateRecipe(recipeId, draft);
      return Success(updated);
    } on AppFailure catch (e) {
      return FailureResult(e);
    } catch (e) {
      return FailureResult(StorageFailure('Không thể cập nhật món ăn: $e'));
    }
  }

  Future<Result<void>> toggleFavorite(
    String recipeId, {
    required bool isFavorite,
  }) async {
    try {
      await _repository.toggleFavorite(recipeId, isFavorite: isFavorite);
      return const Success(null);
    } on AppFailure catch (e) {
      return FailureResult(e);
    } catch (e) {
      return FailureResult(
        StorageFailure('Không thể cập nhật trạng thái yêu thích: $e'),
      );
    }
  }

  Future<Result<void>> deleteRecipe(String recipeId) async {
    try {
      await _repository.deleteRecipe(recipeId);
      return const Success(null);
    } on AppFailure catch (e) {
      return FailureResult(e);
    } catch (e) {
      return FailureResult(StorageFailure('Không thể xóa món ăn: $e'));
    }
  }
}

final recipeControllerProvider = Provider<RecipeController>((ref) {
  return RecipeController(ref.watch(recipeRepositoryProvider));
});
