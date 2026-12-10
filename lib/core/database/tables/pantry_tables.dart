import 'package:drift/drift.dart';

/// Canonical per-owner ingredient catalog shared across pantry and recipes.
@DataClassName('IngredientRow')
class Ingredients extends Table {
  TextColumn get id => text()();
  TextColumn get ownerId => text()();
  TextColumn get name => text()();
  TextColumn get normalizedName => text()();
  TextColumn get unitGroup => text()();
  TextColumn get defaultUnit => text()();
  BoolColumn get isStarterCatalog =>
      boolean().withDefault(const Constant(false))();
  IntColumn get version => integer().nullable()();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAtUtc => dateTime()();
  DateTimeColumn get updatedAtUtc => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Individual inventory lots for an [Ingredient], supporting multiple batches
/// and optional local calendar expiry dates (`YYYY-MM-DD`).
@DataClassName('PantryLotRow')
class PantryLots extends Table {
  TextColumn get id => text()();
  TextColumn get ownerId => text()();
  TextColumn get ingredientId => text().references(Ingredients, #id)();
  IntColumn get quantityMillis => integer()();
  TextColumn get unit => text()();
  TextColumn get expiryDateIso => text().nullable()();
  BoolColumn get hasHistory => boolean().withDefault(const Constant(false))();
  IntColumn get version => integer().nullable()();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAtUtc => dateTime()();
  DateTimeColumn get updatedAtUtc => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}
