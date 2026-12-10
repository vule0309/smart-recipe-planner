import 'package:drift/drift.dart';

import '../../features/sync/domain/outbox_entry.dart';
import '../ownership/owner_context.dart';
import '../utils/id_generator.dart';
import 'tables/cooking_tables.dart';
import 'tables/meal_plan_tables.dart';
import 'tables/pantry_tables.dart';
import 'tables/recipe_tables.dart';
import 'tables/sync_tables.dart';

part 'app_database.g.dart';

/// Central Drift SQLite database for local-first storage and outbox persistence.
@DriftDatabase(
  tables: [
    SyncOutboxEntries,
    SyncCursors,
    Ingredients,
    PantryLots,
    Recipes,
    RecipeIngredients,
    RecipeSteps,
    MealEntries,
    CookingEvents,
    StockMovements,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  @override
  int get schemaVersion => 5;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (Migrator m) async {
      await m.createAll();
    },
    onUpgrade: (Migrator m, int from, int to) async {
      if (from < 2) {
        await m.createTable(ingredients);
        await m.createTable(pantryLots);
      }
      if (from < 3) {
        await m.createTable(recipes);
        await m.createTable(recipeIngredients);
        await m.createTable(recipeSteps);
      }
      if (from < 4) {
        await m.createTable(mealEntries);
      }
      if (from < 5) {
        await m.createTable(cookingEvents);
        await m.createTable(stockMovements);
      }
    },
    beforeOpen: (OpeningDetails details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );

  /// Executes [action] inside a single atomic SQLite transaction.
  Future<T> runInTransaction<T>(Future<T> Function() action) {
    return transaction(action);
  }

  /// Writes a domain mutation and its outbox entry atomically in one transaction.
  Future<OutboxEntry> writeWithOutbox({
    required OwnerContext owner,
    required IdGenerator idGenerator,
    required NewOutboxOperation operation,
    required Future<void> Function() writeDomainData,
    DateTime? nowUtc,
  }) {
    return transaction(() async {
      await writeDomainData();
      return insertOutboxOperation(
        owner: owner,
        idGenerator: idGenerator,
        operation: operation,
        nowUtc: nowUtc,
      );
    });
  }

  /// Inserts an outbox record for [owner]. Should be called inside a transaction.
  Future<OutboxEntry> insertOutboxOperation({
    required OwnerContext owner,
    required IdGenerator idGenerator,
    required NewOutboxOperation operation,
    DateTime? nowUtc,
  }) async {
    final timestamp = (nowUtc ?? DateTime.now()).toUtc();
    final opId = operation.operationId ?? idGenerator.nextId();

    await into(syncOutboxEntries).insert(
      SyncOutboxEntriesCompanion.insert(
        operationId: opId,
        ownerId: owner.ownerId,
        aggregateType: operation.aggregateType,
        aggregateId: operation.aggregateId,
        operationType: operation.operationType,
        payloadVersion: Value(operation.payloadVersion),
        payloadJson: operation.payloadJson,
        baseVersion: Value(operation.baseVersion),
        dependsOnOperationId: Value(operation.dependsOnOperationId),
        status: OutboxStatus.pending.name,
        retryCount: const Value(0),
        createdAtUtc: timestamp,
        updatedAtUtc: timestamp,
      ),
    );

    return OutboxEntry(
      operationId: opId,
      ownerId: owner.ownerId,
      aggregateType: operation.aggregateType,
      aggregateId: operation.aggregateId,
      operationType: operation.operationType,
      payloadVersion: operation.payloadVersion,
      payloadJson: operation.payloadJson,
      baseVersion: operation.baseVersion,
      dependsOnOperationId: operation.dependsOnOperationId,
      status: OutboxStatus.pending,
      retryCount: 0,
      createdAtUtc: timestamp,
      updatedAtUtc: timestamp,
    );
  }
}
