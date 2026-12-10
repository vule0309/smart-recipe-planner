import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/errors/app_failure.dart';
import '../../../core/ownership/owner_context.dart';
import '../../../core/ownership/owner_context_notifier.dart';
import '../../../core/quantity/measurement_unit.dart';
import '../../../core/utils/id_generator.dart';
import '../../sync/domain/outbox_entry.dart';
import '../domain/recipe.dart';
import '../domain/recipe_repository.dart';

/// Drift-backed [RecipeRepository] enforcing owner isolation, catalog/unit
/// validation, and atomic outbox recording.
class DriftRecipeRepository implements RecipeRepository {
  DriftRecipeRepository({
    required AppDatabase database,
    required this._ownerContextProvider,
    required this._idGenerator,
  }) : _db = database;

  final AppDatabase _db;
  final OwnerContextProvider _ownerContextProvider;
  final IdGenerator _idGenerator;

  @override
  Future<List<Recipe>> listRecipes({
    String? query,
    bool favoritesOnly = false,
  }) async {
    final owner = _ownerContextProvider.requireOwner();
    final rows = await _recipesQuery(
      ownerId: owner.ownerId,
      favoritesOnly: favoritesOnly,
    ).get();
    final hydrated = await _hydrateRecipes(owner.ownerId, rows);
    return _applyQueryFilter(hydrated, query);
  }

  @override
  Stream<List<Recipe>> watchRecipes({
    String? query,
    bool favoritesOnly = false,
  }) {
    final owner = _ownerContextProvider.requireOwner();
    return _recipesQuery(
      ownerId: owner.ownerId,
      favoritesOnly: favoritesOnly,
    ).watch().asyncMap((rows) async {
      final hydrated = await _hydrateRecipes(owner.ownerId, rows);
      return _applyQueryFilter(hydrated, query);
    });
  }

  @override
  Future<Recipe?> findById(String recipeId) async {
    final owner = _ownerContextProvider.requireOwner();
    final row =
        await (_db.select(_db.recipes)..where(
              (tbl) =>
                  tbl.ownerId.equals(owner.ownerId) &
                  tbl.id.equals(recipeId) &
                  tbl.isDeleted.equals(false),
            ))
            .getSingleOrNull();
    if (row == null) return null;
    final list = await _hydrateRecipes(owner.ownerId, [row]);
    return list.first;
  }

  @override
  Future<Recipe> createRecipe(RecipeDraft draft) async {
    final owner = _ownerContextProvider.requireOwner();
    await _validateDraft(owner.ownerId, draft);

    final recipeId = _idGenerator.nextId();
    final now = DateTime.now().toUtc();
    final ingredientEntities = _buildIngredients(recipeId, draft.ingredients);
    final stepEntities = _buildSteps(recipeId, draft.steps);

    await _db.writeWithOutbox(
      owner: owner,
      idGenerator: _idGenerator,
      nowUtc: now,
      operation: NewOutboxOperation(
        aggregateType: 'recipe',
        aggregateId: recipeId,
        operationType: OutboxOperationTypes.create,
        payloadJson: _encodeRecipePayload(
          recipeId: recipeId,
          draft: draft,
          ingredients: ingredientEntities,
          steps: stepEntities,
        ),
      ),
      writeDomainData: () async {
        await _db
            .into(_db.recipes)
            .insert(
              RecipesCompanion.insert(
                id: recipeId,
                ownerId: owner.ownerId,
                name: draft.name.trim(),
                baseServings: draft.baseServings,
                estimatedMinutes: Value(draft.estimatedMinutes),
                isFavorite: Value(draft.isFavorite),
                source: draft.source.name,
                createdAtUtc: now,
                updatedAtUtc: now,
              ),
            );
        await _insertChildren(owner.ownerId, ingredientEntities, stepEntities);
      },
    );

    return Recipe(
      id: recipeId,
      ownerId: owner.ownerId,
      name: draft.name.trim(),
      baseServings: draft.baseServings,
      estimatedMinutes: draft.estimatedMinutes,
      isFavorite: draft.isFavorite,
      source: draft.source,
      ingredients: ingredientEntities,
      steps: stepEntities,
      createdAtUtc: now,
      updatedAtUtc: now,
    );
  }

  @override
  Future<Recipe> updateRecipe(String recipeId, RecipeDraft draft) async {
    final owner = _ownerContextProvider.requireOwner();
    await _validateDraft(owner.ownerId, draft);

    final existing =
        await (_db.select(_db.recipes)..where(
              (tbl) =>
                  tbl.ownerId.equals(owner.ownerId) &
                  tbl.id.equals(recipeId) &
                  tbl.isDeleted.equals(false),
            ))
            .getSingleOrNull();
    if (existing == null) {
      throw NotFoundFailure(
        'Không tìm thấy món ăn $recipeId.',
        code: 'recipe_not_found',
      );
    }

    final now = DateTime.now().toUtc();
    final ingredientEntities = _buildIngredients(recipeId, draft.ingredients);
    final stepEntities = _buildSteps(recipeId, draft.steps);

    await _db.writeWithOutbox(
      owner: owner,
      idGenerator: _idGenerator,
      nowUtc: now,
      operation: NewOutboxOperation(
        aggregateType: 'recipe',
        aggregateId: recipeId,
        operationType: OutboxOperationTypes.update,
        baseVersion: existing.version,
        payloadJson: _encodeRecipePayload(
          recipeId: recipeId,
          draft: draft,
          ingredients: ingredientEntities,
          steps: stepEntities,
        ),
      ),
      writeDomainData: () async {
        await (_db.update(_db.recipes)..where(
              (tbl) =>
                  tbl.ownerId.equals(owner.ownerId) & tbl.id.equals(recipeId),
            ))
            .write(
              RecipesCompanion(
                name: Value(draft.name.trim()),
                baseServings: Value(draft.baseServings),
                estimatedMinutes: Value(draft.estimatedMinutes),
                isFavorite: Value(draft.isFavorite),
                updatedAtUtc: Value(now),
              ),
            );
        await (_db.delete(_db.recipeIngredients)..where(
              (tbl) =>
                  tbl.ownerId.equals(owner.ownerId) &
                  tbl.recipeId.equals(recipeId),
            ))
            .go();
        await (_db.delete(_db.recipeSteps)..where(
              (tbl) =>
                  tbl.ownerId.equals(owner.ownerId) &
                  tbl.recipeId.equals(recipeId),
            ))
            .go();
        await _insertChildren(owner.ownerId, ingredientEntities, stepEntities);
      },
    );

    return Recipe(
      id: recipeId,
      ownerId: owner.ownerId,
      name: draft.name.trim(),
      baseServings: draft.baseServings,
      estimatedMinutes: draft.estimatedMinutes,
      isFavorite: draft.isFavorite,
      source: RecipeSource.values.byName(existing.source),
      ingredients: ingredientEntities,
      steps: stepEntities,
      version: existing.version,
      createdAtUtc: existing.createdAtUtc,
      updatedAtUtc: now,
    );
  }

  @override
  Future<void> toggleFavorite(
    String recipeId, {
    required bool isFavorite,
  }) async {
    final owner = _ownerContextProvider.requireOwner();
    final existing =
        await (_db.select(_db.recipes)..where(
              (tbl) =>
                  tbl.ownerId.equals(owner.ownerId) &
                  tbl.id.equals(recipeId) &
                  tbl.isDeleted.equals(false),
            ))
            .getSingleOrNull();
    if (existing == null) {
      throw NotFoundFailure(
        'Không tìm thấy món ăn $recipeId.',
        code: 'recipe_not_found',
      );
    }

    final now = DateTime.now().toUtc();
    await _db.writeWithOutbox(
      owner: owner,
      idGenerator: _idGenerator,
      nowUtc: now,
      operation: NewOutboxOperation(
        aggregateType: 'recipe',
        aggregateId: recipeId,
        operationType: OutboxOperationTypes.update,
        baseVersion: existing.version,
        payloadJson: jsonEncode({'id': recipeId, 'isFavorite': isFavorite}),
      ),
      writeDomainData: () async {
        await (_db.update(_db.recipes)..where(
              (tbl) =>
                  tbl.ownerId.equals(owner.ownerId) & tbl.id.equals(recipeId),
            ))
            .write(
              RecipesCompanion(
                isFavorite: Value(isFavorite),
                updatedAtUtc: Value(now),
              ),
            );
      },
    );
  }

  @override
  Future<void> deleteRecipe(String recipeId) async {
    final owner = _ownerContextProvider.requireOwner();
    final existing =
        await (_db.select(_db.recipes)..where(
              (tbl) =>
                  tbl.ownerId.equals(owner.ownerId) &
                  tbl.id.equals(recipeId) &
                  tbl.isDeleted.equals(false),
            ))
            .getSingleOrNull();
    if (existing == null) {
      throw NotFoundFailure(
        'Không tìm thấy món ăn $recipeId.',
        code: 'recipe_not_found',
      );
    }

    final now = DateTime.now().toUtc();
    await _db.writeWithOutbox(
      owner: owner,
      idGenerator: _idGenerator,
      nowUtc: now,
      operation: NewOutboxOperation(
        aggregateType: 'recipe',
        aggregateId: recipeId,
        operationType: OutboxOperationTypes.softDelete,
        baseVersion: existing.version,
        payloadJson: jsonEncode({'id': recipeId, 'isDeleted': true}),
      ),
      writeDomainData: () async {
        await (_db.update(_db.recipes)..where(
              (tbl) =>
                  tbl.ownerId.equals(owner.ownerId) & tbl.id.equals(recipeId),
            ))
            .write(
              RecipesCompanion(
                isDeleted: const Value(true),
                updatedAtUtc: Value(now),
              ),
            );
      },
    );
  }

  Future<void> _validateDraft(String ownerId, RecipeDraft draft) async {
    if (draft.name.trim().isEmpty) {
      throw const ValidationFailure('Tên món ăn không được để trống.');
    }
    if (draft.baseServings <= 0) {
      throw const ValidationFailure('Số khẩu phần gốc phải lớn hơn 0.');
    }
    if (draft.estimatedMinutes != null && draft.estimatedMinutes! <= 0) {
      throw const ValidationFailure('Thời gian nấu dự kiến phải lớn hơn 0.');
    }
    if (draft.ingredients.isEmpty) {
      throw const ValidationFailure('Món ăn cần ít nhất một nguyên liệu.');
    }
    final nonEmptySteps = draft.steps
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (nonEmptySteps.isEmpty) {
      throw const ValidationFailure('Món ăn cần ít nhất một bước chế biến.');
    }

    for (final item in draft.ingredients) {
      if (item.displayName.trim().isEmpty) {
        throw const ValidationFailure('Tên nguyên liệu không được để trống.');
      }
      if (item.quantity != null && !item.quantity!.isPositive) {
        throw ValidationFailure(
          'Định lượng của "${item.displayName}" phải lớn hơn 0.',
        );
      }
      if (item.ingredientId != null) {
        final catalogRow =
            await (_db.select(_db.ingredients)..where(
                  (tbl) =>
                      tbl.ownerId.equals(ownerId) &
                      tbl.id.equals(item.ingredientId!) &
                      tbl.isDeleted.equals(false),
                ))
                .getSingleOrNull();
        if (catalogRow == null) {
          throw NotFoundFailure(
            'Không tìm thấy nguyên liệu chuẩn cho "${item.displayName}".',
            code: 'ingredient_not_found',
          );
        }
        if (item.quantity != null) {
          final defaultUnit = MeasurementUnit.fromCode(catalogRow.defaultUnit);
          if (!item.quantity!.unit.isCompatibleWith(defaultUnit)) {
            throw ValidationFailure(
              'Đơn vị ${item.quantity!.unit.labelVi} không tương thích với '
              '${catalogRow.name} (${defaultUnit.labelVi}).',
              code: 'incompatible_units',
            );
          }
        }
      } else if (!item.isOptional && item.quantity != null) {
        throw ValidationFailure(
          'Nguyên liệu "${item.displayName}" cần liên kết với danh mục chuẩn.',
          code: 'unmapped_ingredient',
        );
      }
    }
  }

  List<RecipeIngredient> _buildIngredients(
    String recipeId,
    List<RecipeIngredientDraft> drafts,
  ) {
    return [
      for (var i = 0; i < drafts.length; i++)
        RecipeIngredient(
          id: _idGenerator.nextId(),
          recipeId: recipeId,
          ingredientId: drafts[i].ingredientId,
          displayName: drafts[i].displayName.trim(),
          quantityMillis: drafts[i].quantity?.millis,
          unit: drafts[i].quantity?.unit,
          isOptional: drafts[i].isOptional,
          note: drafts[i].note?.trim(),
          sortOrder: i,
        ),
    ];
  }

  List<RecipeStep> _buildSteps(String recipeId, List<String> steps) {
    final cleaned = steps
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    return [
      for (var i = 0; i < cleaned.length; i++)
        RecipeStep(
          id: _idGenerator.nextId(),
          recipeId: recipeId,
          stepNumber: i + 1,
          instruction: cleaned[i],
        ),
    ];
  }

  Future<void> _insertChildren(
    String ownerId,
    List<RecipeIngredient> ingredients,
    List<RecipeStep> steps,
  ) async {
    for (final item in ingredients) {
      await _db
          .into(_db.recipeIngredients)
          .insert(
            RecipeIngredientsCompanion.insert(
              id: item.id,
              ownerId: ownerId,
              recipeId: item.recipeId,
              ingredientId: Value(item.ingredientId),
              displayName: item.displayName,
              quantityMillis: Value(item.quantityMillis),
              unit: Value(item.unit?.code),
              isOptional: Value(item.isOptional),
              note: Value(item.note),
              sortOrder: item.sortOrder,
            ),
          );
    }
    for (final step in steps) {
      await _db
          .into(_db.recipeSteps)
          .insert(
            RecipeStepsCompanion.insert(
              id: step.id,
              ownerId: ownerId,
              recipeId: step.recipeId,
              stepNumber: step.stepNumber,
              instruction: step.instruction,
            ),
          );
    }
  }

  SimpleSelectStatement<$RecipesTable, RecipeRow> _recipesQuery({
    required String ownerId,
    required bool favoritesOnly,
  }) {
    return _db.select(_db.recipes)
      ..where((tbl) {
        final base = tbl.ownerId.equals(ownerId) & tbl.isDeleted.equals(false);
        if (!favoritesOnly) return base;
        return base & tbl.isFavorite.equals(true);
      })
      ..orderBy([(tbl) => OrderingTerm.desc(tbl.updatedAtUtc)]);
  }

  Future<List<Recipe>> _hydrateRecipes(
    String ownerId,
    List<RecipeRow> rows,
  ) async {
    if (rows.isEmpty) return const [];
    final recipeIds = rows.map((r) => r.id).toList(growable: false);

    final ingRows =
        await (_db.select(_db.recipeIngredients)
              ..where(
                (tbl) =>
                    tbl.ownerId.equals(ownerId) & tbl.recipeId.isIn(recipeIds),
              )
              ..orderBy([(tbl) => OrderingTerm.asc(tbl.sortOrder)]))
            .get();
    final stepRows =
        await (_db.select(_db.recipeSteps)
              ..where(
                (tbl) =>
                    tbl.ownerId.equals(ownerId) & tbl.recipeId.isIn(recipeIds),
              )
              ..orderBy([(tbl) => OrderingTerm.asc(tbl.stepNumber)]))
            .get();

    final ingMap = <String, List<RecipeIngredient>>{};
    for (final r in ingRows) {
      ingMap
          .putIfAbsent(r.recipeId, () => [])
          .add(
            RecipeIngredient(
              id: r.id,
              recipeId: r.recipeId,
              ingredientId: r.ingredientId,
              displayName: r.displayName,
              quantityMillis: r.quantityMillis,
              unit: r.unit == null ? null : MeasurementUnit.fromCode(r.unit!),
              isOptional: r.isOptional,
              note: r.note,
              sortOrder: r.sortOrder,
            ),
          );
    }

    final stepMap = <String, List<RecipeStep>>{};
    for (final s in stepRows) {
      stepMap
          .putIfAbsent(s.recipeId, () => [])
          .add(
            RecipeStep(
              id: s.id,
              recipeId: s.recipeId,
              stepNumber: s.stepNumber,
              instruction: s.instruction,
            ),
          );
    }

    return rows
        .map(
          (r) => Recipe(
            id: r.id,
            ownerId: r.ownerId,
            name: r.name,
            baseServings: r.baseServings,
            estimatedMinutes: r.estimatedMinutes,
            isFavorite: r.isFavorite,
            source: RecipeSource.values.byName(r.source),
            ingredients: ingMap[r.id] ?? const [],
            steps: stepMap[r.id] ?? const [],
            version: r.version,
            isDeleted: r.isDeleted,
            createdAtUtc: r.createdAtUtc,
            updatedAtUtc: r.updatedAtUtc,
          ),
        )
        .toList(growable: false);
  }

  List<Recipe> _applyQueryFilter(List<Recipe> recipes, String? query) {
    final trimmed = query?.trim().toLowerCase() ?? '';
    if (trimmed.isEmpty) return recipes;
    return recipes
        .where((recipe) {
          if (recipe.name.toLowerCase().contains(trimmed)) return true;
          return recipe.ingredients.any(
            (i) => i.displayName.toLowerCase().contains(trimmed),
          );
        })
        .toList(growable: false);
  }

  String _encodeRecipePayload({
    required String recipeId,
    required RecipeDraft draft,
    required List<RecipeIngredient> ingredients,
    required List<RecipeStep> steps,
  }) {
    return jsonEncode({
      'id': recipeId,
      'name': draft.name.trim(),
      'baseServings': draft.baseServings,
      'estimatedMinutes': draft.estimatedMinutes,
      'isFavorite': draft.isFavorite,
      'source': draft.source.name,
      'ingredients': ingredients
          .map(
            (i) => {
              'id': i.id,
              'ingredientId': i.ingredientId,
              'displayName': i.displayName,
              'quantityMillis': i.quantityMillis,
              'unit': i.unit?.code,
              'isOptional': i.isOptional,
              'note': i.note,
              'sortOrder': i.sortOrder,
            },
          )
          .toList(growable: false),
      'steps': steps
          .map(
            (s) => {
              'id': s.id,
              'stepNumber': s.stepNumber,
              'instruction': s.instruction,
            },
          )
          .toList(growable: false),
    });
  }
}

final recipeRepositoryProvider = Provider<RecipeRepository>((ref) {
  return DriftRecipeRepository(
    database: ref.watch(appDatabaseProvider),
    ownerContextProvider: ref.watch(ownerContextProvider.notifier),
    idGenerator: ref.watch(idGeneratorProvider),
  );
});
