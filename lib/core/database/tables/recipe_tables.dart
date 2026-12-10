import 'package:drift/drift.dart';

import 'pantry_tables.dart';

/// Saved recipe header belonging to an owner.
@DataClassName('RecipeRow')
class Recipes extends Table {
  TextColumn get id => text()();
  TextColumn get ownerId => text()();
  TextColumn get name => text()();
  IntColumn get baseServings => integer()();
  IntColumn get estimatedMinutes => integer().nullable()();
  BoolColumn get isFavorite => boolean().withDefault(const Constant(false))();
  TextColumn get source => text()();
  IntColumn get version => integer().nullable()();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAtUtc => dateTime()();
  DateTimeColumn get updatedAtUtc => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Ingredient line item belonging to a [Recipes] entry.
@DataClassName('RecipeIngredientRow')
class RecipeIngredients extends Table {
  TextColumn get id => text()();
  TextColumn get ownerId => text()();
  TextColumn get recipeId => text().references(Recipes, #id)();
  TextColumn get ingredientId =>
      text().nullable().references(Ingredients, #id)();
  TextColumn get displayName => text()();
  IntColumn get quantityMillis => integer().nullable()();
  TextColumn get unit => text().nullable()();
  BoolColumn get isOptional => boolean().withDefault(const Constant(false))();
  TextColumn get note => text().nullable()();
  IntColumn get sortOrder => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Ordered instruction step belonging to a [Recipes] entry.
@DataClassName('RecipeStepRow')
class RecipeSteps extends Table {
  TextColumn get id => text()();
  TextColumn get ownerId => text()();
  TextColumn get recipeId => text().references(Recipes, #id)();
  IntColumn get stepNumber => integer()();
  TextColumn get instruction => text()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}
