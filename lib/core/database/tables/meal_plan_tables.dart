import 'package:drift/drift.dart';

/// Scheduled dish entries for the weekly meal planner, storing an immutable
/// recipe snapshot at the time the dish is added.
@DataClassName('MealEntryRow')
class MealEntries extends Table {
  TextColumn get id => text()();
  TextColumn get ownerId => text()();
  TextColumn get mealDateIso => text()();
  TextColumn get mealSlot => text()();
  IntColumn get plannedServings => integer()();
  TextColumn get sourceRecipeId => text().nullable()();
  TextColumn get snapshotJson => text()();
  TextColumn get cookingStatus => text()();
  IntColumn get version => integer().nullable()();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAtUtc => dateTime()();
  DateTimeColumn get updatedAtUtc => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}
