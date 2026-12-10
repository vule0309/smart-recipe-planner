import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/errors/app_failure.dart';
import '../../../core/ownership/owner_context.dart';
import '../../../core/ownership/owner_context_notifier.dart';
import '../../../core/quantity/exact_quantity.dart';
import '../../../core/quantity/measurement_unit.dart';
import '../../../core/time/local_date.dart';
import '../../../core/utils/id_generator.dart';
import '../../sync/domain/outbox_entry.dart';
import '../domain/ingredient.dart';
import '../domain/pantry_lot.dart';
import '../domain/pantry_repository.dart';
import '../domain/starter_ingredients.dart';

/// Drift-backed [PantryRepository] with owner isolation, unit validation,
/// history-safe deletion, and atomic outbox recording.
class DriftPantryRepository implements PantryRepository {
  DriftPantryRepository({
    required AppDatabase database,
    required this._ownerContextProvider,
    required this._idGenerator,
  }) : _db = database;

  final AppDatabase _db;
  final OwnerContextProvider _ownerContextProvider;
  final IdGenerator _idGenerator;

  @override
  Future<void> ensureStarterCatalog() async {
    final owner = _ownerContextProvider.requireOwner();
    await _db.runInTransaction(() async {
      final existing = await (_db.select(
        _db.ingredients,
      )..where((tbl) => tbl.ownerId.equals(owner.ownerId))).get();
      final existingNames = existing.map((e) => e.normalizedName).toSet();
      final now = DateTime.now().toUtc();

      for (final seed in StarterIngredientCatalog.items) {
        final normalized = Ingredient.normalizeName(seed.name);
        if (existingNames.contains(normalized)) continue;

        final id = 'starter_${owner.ownerId}_${seed.key}';
        await _db
            .into(_db.ingredients)
            .insert(
              IngredientsCompanion.insert(
                id: id,
                ownerId: owner.ownerId,
                name: seed.name,
                normalizedName: normalized,
                unitGroup: seed.unitGroup.name,
                defaultUnit: seed.defaultUnit.code,
                isStarterCatalog: const Value(true),
                createdAtUtc: now,
                updatedAtUtc: now,
              ),
              mode: InsertMode.insertOrIgnore,
            );
      }
    });
  }

  @override
  Future<List<Ingredient>> listIngredients() async {
    final owner = _ownerContextProvider.requireOwner();
    final rows = await _ingredientsQuery(owner.ownerId).get();
    return rows.map(_mapIngredient).toList(growable: false);
  }

  @override
  Stream<List<Ingredient>> watchIngredients() {
    final owner = _ownerContextProvider.requireOwner();
    return _ingredientsQuery(owner.ownerId)
        .watch()
        .map((rows) => rows.map(_mapIngredient).toList(growable: false));
  }

  SimpleSelectStatement<$IngredientsTable, IngredientRow> _ingredientsQuery(
    String ownerId,
  ) {
    return _db.select(_db.ingredients)
      ..where(
        (tbl) => tbl.ownerId.equals(ownerId) & tbl.isDeleted.equals(false),
      )
      ..orderBy([(tbl) => OrderingTerm.asc(tbl.name)]);
  }

  @override
  Future<Ingredient?> findIngredientById(String ingredientId) async {
    final owner = _ownerContextProvider.requireOwner();
    final row =
        await (_db.select(_db.ingredients)..where(
              (tbl) =>
                  tbl.ownerId.equals(owner.ownerId) &
                  tbl.id.equals(ingredientId) &
                  tbl.isDeleted.equals(false),
            ))
            .getSingleOrNull();
    return row == null ? null : _mapIngredient(row);
  }

  @override
  Future<Ingredient> createIngredient({
    required String name,
    required MeasurementUnit defaultUnit,
  }) async {
    final owner = _ownerContextProvider.requireOwner();
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw const ValidationFailure('Tên nguyên liệu không được để trống.');
    }
    final normalized = Ingredient.normalizeName(trimmed);

    final duplicate =
        await (_db.select(_db.ingredients)..where(
              (tbl) =>
                  tbl.ownerId.equals(owner.ownerId) &
                  tbl.normalizedName.equals(normalized) &
                  tbl.isDeleted.equals(false),
            ))
            .getSingleOrNull();
    if (duplicate != null) {
      throw ValidationFailure(
        'Nguyên liệu "$trimmed" đã có trong danh mục.',
        code: 'duplicate_ingredient',
      );
    }

    final id = _idGenerator.nextId();
    final now = DateTime.now().toUtc();

    await _db.writeWithOutbox(
      owner: owner,
      idGenerator: _idGenerator,
      nowUtc: now,
      operation: NewOutboxOperation(
        aggregateType: 'ingredient',
        aggregateId: id,
        operationType: OutboxOperationTypes.create,
        payloadJson: jsonEncode({
          'id': id,
          'name': trimmed,
          'normalizedName': normalized,
          'unitGroup': defaultUnit.group.name,
          'defaultUnit': defaultUnit.code,
          'isStarterCatalog': false,
        }),
      ),
      writeDomainData: () async {
        await _db
            .into(_db.ingredients)
            .insert(
              IngredientsCompanion.insert(
                id: id,
                ownerId: owner.ownerId,
                name: trimmed,
                normalizedName: normalized,
                unitGroup: defaultUnit.group.name,
                defaultUnit: defaultUnit.code,
                isStarterCatalog: const Value(false),
                createdAtUtc: now,
                updatedAtUtc: now,
              ),
            );
      },
    );

    return Ingredient(
      id: id,
      ownerId: owner.ownerId,
      name: trimmed,
      normalizedName: normalized,
      unitGroup: defaultUnit.group,
      defaultUnit: defaultUnit,
      isStarterCatalog: false,
      createdAtUtc: now,
      updatedAtUtc: now,
    );
  }

  @override
  Future<List<PantryLot>> listLots({String? ingredientId}) async {
    final owner = _ownerContextProvider.requireOwner();
    final rows = await _lotsQuery(
      ownerId: owner.ownerId,
      ingredientId: ingredientId,
    ).get();
    return rows.map(_mapLot).toList(growable: false);
  }

  @override
  Stream<List<PantryLot>> watchLots({String? ingredientId}) {
    final owner = _ownerContextProvider.requireOwner();
    return _lotsQuery(
      ownerId: owner.ownerId,
      ingredientId: ingredientId,
    ).watch().map((rows) => rows.map(_mapLot).toList(growable: false));
  }

  @override
  Future<PantryLot> addLot({
    required String ingredientId,
    required ExactQuantity quantity,
    LocalDate? expiryDate,
  }) async {
    final owner = _ownerContextProvider.requireOwner();
    if (!quantity.isPositive) {
      throw const ValidationFailure('Số lượng lô mới phải lớn hơn 0.');
    }

    final ingredient = await findIngredientById(ingredientId);
    if (ingredient == null) {
      throw NotFoundFailure(
        'Không tìm thấy nguyên liệu $ingredientId.',
        code: 'ingredient_not_found',
      );
    }
    if (!quantity.unit.isCompatibleWith(ingredient.defaultUnit)) {
      throw ValidationFailure(
        'Đơn vị ${quantity.unit.labelVi} không tương thích với '
        '${ingredient.name} (${ingredient.defaultUnit.labelVi}).',
        code: 'incompatible_units',
      );
    }

    final id = _idGenerator.nextId();
    final now = DateTime.now().toUtc();
    final expiryIso = expiryDate?.toIsoString();

    await _db.writeWithOutbox(
      owner: owner,
      idGenerator: _idGenerator,
      nowUtc: now,
      operation: NewOutboxOperation(
        aggregateType: 'pantry_lot',
        aggregateId: id,
        operationType: OutboxOperationTypes.create,
        payloadJson: jsonEncode({
          'id': id,
          'ingredientId': ingredientId,
          'quantityMillis': quantity.millis,
          'unit': quantity.unit.code,
          'expiryDateIso': expiryIso,
        }),
      ),
      writeDomainData: () async {
        await _db
            .into(_db.pantryLots)
            .insert(
              PantryLotsCompanion.insert(
                id: id,
                ownerId: owner.ownerId,
                ingredientId: ingredientId,
                quantityMillis: quantity.millis,
                unit: quantity.unit.code,
                expiryDateIso: Value(expiryIso),
                createdAtUtc: now,
                updatedAtUtc: now,
              ),
            );
      },
    );

    return PantryLot(
      id: id,
      ownerId: owner.ownerId,
      ingredientId: ingredientId,
      quantityMillis: quantity.millis,
      unit: quantity.unit,
      expiryDate: expiryDate,
      hasHistory: false,
      createdAtUtc: now,
      updatedAtUtc: now,
    );
  }

  @override
  Future<PantryLot> updateLot({
    required String lotId,
    required ExactQuantity quantity,
    LocalDate? expiryDate,
  }) async {
    final owner = _ownerContextProvider.requireOwner();
    if (quantity.isNegative) {
      throw const ValidationFailure('Số lượng không được âm.');
    }

    final existingRow = await _findLotRow(ownerId: owner.ownerId, lotId: lotId);
    if (existingRow == null) {
      throw NotFoundFailure(
        'Không tìm thấy lô nguyên liệu $lotId.',
        code: 'lot_not_found',
      );
    }

    final ingredient = await findIngredientById(existingRow.ingredientId);
    if (ingredient == null) {
      throw NotFoundFailure(
        'Không tìm thấy nguyên liệu ${existingRow.ingredientId}.',
        code: 'ingredient_not_found',
      );
    }
    if (!quantity.unit.isCompatibleWith(ingredient.defaultUnit)) {
      throw ValidationFailure(
        'Đơn vị ${quantity.unit.labelVi} không tương thích với '
        '${ingredient.name} (${ingredient.defaultUnit.labelVi}).',
        code: 'incompatible_units',
      );
    }

    final now = DateTime.now().toUtc();
    final expiryIso = expiryDate?.toIsoString();

    await _db.writeWithOutbox(
      owner: owner,
      idGenerator: _idGenerator,
      nowUtc: now,
      operation: NewOutboxOperation(
        aggregateType: 'pantry_lot',
        aggregateId: lotId,
        operationType: existingRow.hasHistory
            ? OutboxOperationTypes.stockAdjust
            : OutboxOperationTypes.update,
        baseVersion: existingRow.version,
        payloadJson: jsonEncode({
          'id': lotId,
          'ingredientId': existingRow.ingredientId,
          'quantityMillis': quantity.millis,
          'unit': quantity.unit.code,
          'expiryDateIso': expiryIso,
        }),
      ),
      writeDomainData: () async {
        await (_db.update(_db.pantryLots)..where(
              (tbl) => tbl.ownerId.equals(owner.ownerId) & tbl.id.equals(lotId),
            ))
            .write(
              PantryLotsCompanion(
                quantityMillis: Value(quantity.millis),
                unit: Value(quantity.unit.code),
                expiryDateIso: Value(expiryIso),
                updatedAtUtc: Value(now),
              ),
            );
      },
    );

    return PantryLot(
      id: lotId,
      ownerId: owner.ownerId,
      ingredientId: existingRow.ingredientId,
      quantityMillis: quantity.millis,
      unit: quantity.unit,
      expiryDate: expiryDate,
      hasHistory: existingRow.hasHistory,
      version: existingRow.version,
      createdAtUtc: existingRow.createdAtUtc,
      updatedAtUtc: now,
    );
  }

  @override
  Future<void> removeOrZeroLot(String lotId) async {
    final owner = _ownerContextProvider.requireOwner();
    final existingRow = await _findLotRow(ownerId: owner.ownerId, lotId: lotId);
    if (existingRow == null) {
      throw NotFoundFailure(
        'Không tìm thấy lô nguyên liệu $lotId.',
        code: 'lot_not_found',
      );
    }

    final now = DateTime.now().toUtc();
    if (existingRow.hasHistory) {
      // Preserve lot record for consumption audit and undo; set remaining to 0.
      await _db.writeWithOutbox(
        owner: owner,
        idGenerator: _idGenerator,
        nowUtc: now,
        operation: NewOutboxOperation(
          aggregateType: 'pantry_lot',
          aggregateId: lotId,
          operationType: OutboxOperationTypes.stockAdjust,
          baseVersion: existingRow.version,
          payloadJson: jsonEncode({
            'id': lotId,
            'quantityMillis': 0,
            'reason': 'zero_with_history',
          }),
        ),
        writeDomainData: () async {
          await (_db.update(_db.pantryLots)..where(
                (tbl) =>
                    tbl.ownerId.equals(owner.ownerId) & tbl.id.equals(lotId),
              ))
              .write(
                PantryLotsCompanion(
                  quantityMillis: const Value(0),
                  updatedAtUtc: Value(now),
                ),
              );
        },
      );
      return;
    }

    await _db.writeWithOutbox(
      owner: owner,
      idGenerator: _idGenerator,
      nowUtc: now,
      operation: NewOutboxOperation(
        aggregateType: 'pantry_lot',
        aggregateId: lotId,
        operationType: OutboxOperationTypes.softDelete,
        baseVersion: existingRow.version,
        payloadJson: jsonEncode({'id': lotId, 'isDeleted': true}),
      ),
      writeDomainData: () async {
        await (_db.update(_db.pantryLots)..where(
              (tbl) => tbl.ownerId.equals(owner.ownerId) & tbl.id.equals(lotId),
            ))
            .write(
              PantryLotsCompanion(
                isDeleted: const Value(true),
                updatedAtUtc: Value(now),
              ),
            );
      },
    );
  }

  SimpleSelectStatement<$PantryLotsTable, PantryLotRow> _lotsQuery({
    required String ownerId,
    String? ingredientId,
  }) {
    return _db.select(_db.pantryLots)
      ..where((tbl) {
        final base = tbl.ownerId.equals(ownerId) & tbl.isDeleted.equals(false);
        if (ingredientId == null) return base;
        return base & tbl.ingredientId.equals(ingredientId);
      })
      ..orderBy([(tbl) => OrderingTerm.asc(tbl.createdAtUtc)]);
  }

  Future<PantryLotRow?> _findLotRow({
    required String ownerId,
    required String lotId,
  }) {
    return (_db.select(_db.pantryLots)..where(
          (tbl) =>
              tbl.ownerId.equals(ownerId) &
              tbl.id.equals(lotId) &
              tbl.isDeleted.equals(false),
        ))
        .getSingleOrNull();
  }

  Ingredient _mapIngredient(IngredientRow row) {
    return Ingredient(
      id: row.id,
      ownerId: row.ownerId,
      name: row.name,
      normalizedName: row.normalizedName,
      unitGroup: UnitGroup.values.byName(row.unitGroup),
      defaultUnit: MeasurementUnit.fromCode(row.defaultUnit),
      isStarterCatalog: row.isStarterCatalog,
      version: row.version,
      isDeleted: row.isDeleted,
      createdAtUtc: row.createdAtUtc,
      updatedAtUtc: row.updatedAtUtc,
    );
  }

  PantryLot _mapLot(PantryLotRow row) {
    return PantryLot(
      id: row.id,
      ownerId: row.ownerId,
      ingredientId: row.ingredientId,
      quantityMillis: row.quantityMillis,
      unit: MeasurementUnit.fromCode(row.unit),
      expiryDate: row.expiryDateIso == null
          ? null
          : LocalDate.parse(row.expiryDateIso!),
      hasHistory: row.hasHistory,
      version: row.version,
      isDeleted: row.isDeleted,
      createdAtUtc: row.createdAtUtc,
      updatedAtUtc: row.updatedAtUtc,
    );
  }
}

final pantryRepositoryProvider = Provider<PantryRepository>((ref) {
  return DriftPantryRepository(
    database: ref.watch(appDatabaseProvider),
    ownerContextProvider: ref.watch(ownerContextProvider.notifier),
    idGenerator: ref.watch(idGeneratorProvider),
  );
});
