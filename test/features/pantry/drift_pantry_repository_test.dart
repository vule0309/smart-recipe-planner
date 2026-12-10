import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:smart_recipe_planner/core/database/app_database.dart';
import 'package:smart_recipe_planner/core/errors/app_failure.dart';
import 'package:smart_recipe_planner/core/ownership/owner_context.dart';
import 'package:smart_recipe_planner/core/quantity/exact_quantity.dart';
import 'package:smart_recipe_planner/core/quantity/measurement_unit.dart';
import 'package:smart_recipe_planner/core/time/local_date.dart';
import 'package:smart_recipe_planner/core/utils/id_generator.dart';
import 'package:smart_recipe_planner/features/pantry/data/drift_pantry_repository.dart';
import 'package:smart_recipe_planner/features/pantry/domain/starter_ingredients.dart';
import 'package:smart_recipe_planner/features/sync/data/drift_outbox_repository.dart';
import 'package:smart_recipe_planner/features/sync/domain/outbox_entry.dart';

class _MutableOwnerProvider implements OwnerContextProvider {
  _MutableOwnerProvider(this._owner);
  OwnerContext? _owner;

  @override
  OwnerContext? get currentOwner => _owner;

  @override
  OwnerContext requireOwner() {
    final owner = _owner;
    if (owner == null) throw const OwnerRequiredFailure();
    return owner;
  }

  @override
  Stream<OwnerContext?> watchOwner() => Stream.value(_owner);

  void setOwner(OwnerContext? owner) => _owner = owner;
}

void main() {
  late Directory tempDir;
  late File dbFile;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('srp_pantry_test_');
    dbFile = File(p.join(tempDir.path, 'pantry.sqlite'));
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test(
    'seeds starter catalog, supports multi-lot, and persists across reopen',
    () async {
      final ownerA = OwnerContext.authenticated(ownerId: 'user-a');
      final ownerProvider = _MutableOwnerProvider(ownerA);
      final idGen = UuidV4Generator();

      final db1 = AppDatabase(NativeDatabase(dbFile));
      final repo1 = DriftPantryRepository(
        database: db1,
        ownerContextProvider: ownerProvider,
        idGenerator: idGen,
      );

      await repo1.ensureStarterCatalog();
      await repo1.ensureStarterCatalog(); // idempotent

      final ingredients = await repo1.listIngredients();
      expect(ingredients, hasLength(StarterIngredientCatalog.items.length));

      final egg = ingredients.firstWhere((e) => e.name == 'Trứng gà');
      await repo1.addLot(
        ingredientId: egg.id,
        quantity: ExactQuantity.fromDecimal(4, MeasurementUnit.fruit),
        expiryDate: LocalDate(2026, 12, 12),
      );
      await repo1.addLot(
        ingredientId: egg.id,
        quantity: ExactQuantity.fromDecimal(6, MeasurementUnit.fruit),
        expiryDate: null,
      );
      await db1.close();

      final db2 = AppDatabase(NativeDatabase(dbFile));
      final repo2 = DriftPantryRepository(
        database: db2,
        ownerContextProvider: ownerProvider,
        idGenerator: idGen,
      );
      final persistedLots = await repo2.listLots(ingredientId: egg.id);
      expect(persistedLots, hasLength(2));
      expect(
        persistedLots.map((l) => l.quantityMillis).reduce((a, b) => a + b),
        10000,
      );

      await db2.close();
    },
  );

  test(
    'rejects incompatible units and negative quantities, isolates owners',
    () async {
      final ownerA = OwnerContext.authenticated(ownerId: 'user-a');
      final ownerB = OwnerContext.authenticated(ownerId: 'user-b');
      final ownerProvider = _MutableOwnerProvider(ownerA);
      final db = AppDatabase(NativeDatabase.memory());
      final repo = DriftPantryRepository(
        database: db,
        ownerContextProvider: ownerProvider,
        idGenerator: UuidV4Generator(),
      );

      await repo.ensureStarterCatalog();
      final ingredientsA = await repo.listIngredients();
      final eggA = ingredientsA.firstWhere((e) => e.name == 'Trứng gà');

      await expectLater(
        repo.addLot(
          ingredientId: eggA.id,
          quantity: ExactQuantity.fromDecimal(200, MeasurementUnit.gram),
        ),
        throwsA(isA<ValidationFailure>()),
      );

      await expectLater(
        repo.addLot(
          ingredientId: eggA.id,
          quantity: ExactQuantity.fromDecimal(0, MeasurementUnit.fruit),
        ),
        throwsA(isA<ValidationFailure>()),
      );

      await repo.addLot(
        ingredientId: eggA.id,
        quantity: ExactQuantity.fromDecimal(5, MeasurementUnit.fruit),
      );

      ownerProvider.setOwner(ownerB);
      expect(await repo.listIngredients(), isEmpty);
      expect(await repo.listLots(), isEmpty);

      await db.close();
    },
  );

  test('soft-deletes lot without history, zeroes lot with history', () async {
    final ownerA = OwnerContext.authenticated(ownerId: 'user-a');
    final ownerProvider = _MutableOwnerProvider(ownerA);
    final idGen = UuidV4Generator();
    final db = AppDatabase(NativeDatabase.memory());
    final pantryRepo = DriftPantryRepository(
      database: db,
      ownerContextProvider: ownerProvider,
      idGenerator: idGen,
    );
    final outboxRepo = DriftOutboxRepository(
      database: db,
      ownerContextProvider: ownerProvider,
      idGenerator: idGen,
    );

    final oil = await pantryRepo.createIngredient(
      name: 'Dầu mè',
      defaultUnit: MeasurementUnit.milliliter,
    );
    final lotNoHistory = await pantryRepo.addLot(
      ingredientId: oil.id,
      quantity: ExactQuantity.fromDecimal(250, MeasurementUnit.milliliter),
    );
    final lotWithHistory = await pantryRepo.addLot(
      ingredientId: oil.id,
      quantity: ExactQuantity.fromDecimal(500, MeasurementUnit.milliliter),
    );

    // Simulate existing consumption history on the second lot.
    await (db.update(db.pantryLots)
          ..where((tbl) => tbl.id.equals(lotWithHistory.id)))
        .write(const PantryLotsCompanion(hasHistory: Value(true)));

    await pantryRepo.removeOrZeroLot(lotNoHistory.id);
    await pantryRepo.removeOrZeroLot(lotWithHistory.id);

    final remainingLots = await pantryRepo.listLots(ingredientId: oil.id);
    expect(remainingLots, hasLength(1));
    expect(remainingLots.first.id, lotWithHistory.id);
    expect(remainingLots.first.quantityMillis, 0);
    expect(remainingLots.first.hasHistory, isTrue);

    final outbox = await outboxRepo.listAll();
    expect(
      outbox.any(
        (e) =>
            e.aggregateId == lotNoHistory.id &&
            e.operationType == OutboxOperationTypes.softDelete,
      ),
      isTrue,
    );
    expect(
      outbox.any(
        (e) =>
            e.aggregateId == lotWithHistory.id &&
            e.operationType == OutboxOperationTypes.stockAdjust,
      ),
      isTrue,
    );

    await db.close();
  });
}
