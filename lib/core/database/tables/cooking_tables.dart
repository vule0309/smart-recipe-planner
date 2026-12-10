import 'package:drift/drift.dart';

import 'meal_plan_tables.dart';
import 'pantry_tables.dart';

/// Recorded confirmation/undo event for cooking a [MealEntries] row.
@DataClassName('CookingEventRow')
class CookingEvents extends Table {
  TextColumn get id => text()();
  TextColumn get ownerId => text()();
  TextColumn get mealEntryId => text().references(MealEntries, #id)();
  TextColumn get status => text()();
  TextColumn get actualUsagesJson => text()();
  DateTimeColumn get createdAtUtc => dateTime()();
  DateTimeColumn get updatedAtUtc => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Per-lot inventory ledger entry linked to a [CookingEvents] record.
@DataClassName('StockMovementRow')
class StockMovements extends Table {
  TextColumn get id => text()();
  TextColumn get ownerId => text()();
  TextColumn get cookingEventId => text().references(CookingEvents, #id)();
  TextColumn get pantryLotId => text().references(PantryLots, #id)();
  TextColumn get ingredientId => text()();
  IntColumn get deltaMillis => integer()();
  TextColumn get unit => text()();
  TextColumn get reversedMovementId => text().nullable()();
  DateTimeColumn get createdAtUtc => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}
