import 'recipe.dart';

/// Pure-Dart repository contract for the user's recipe notebook.
abstract interface class RecipeRepository {
  Future<List<Recipe>> listRecipes({String? query, bool favoritesOnly = false});

  Stream<List<Recipe>> watchRecipes({
    String? query,
    bool favoritesOnly = false,
  });

  Future<Recipe?> findById(String recipeId);

  Future<Recipe> createRecipe(RecipeDraft draft);

  Future<Recipe> updateRecipe(String recipeId, RecipeDraft draft);

  Future<void> toggleFavorite(String recipeId, {required bool isFavorite});

  Future<void> deleteRecipe(String recipeId);
}
