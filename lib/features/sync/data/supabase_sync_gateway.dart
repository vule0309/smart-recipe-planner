import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../../core/config/supabase_config.dart';

import '../../pantry/domain/ingredient.dart';
import '../../pantry/domain/starter_ingredients.dart';
import '../domain/outbox_entry.dart';
import '../domain/sync_remote_gateway.dart';

/// Supabase PostgREST implementation of [SyncRemoteGateway].
class SupabaseSyncGateway implements SyncRemoteGateway {
  SupabaseSyncGateway(this._client);

  final sb.SupabaseClient _client;

  @override
  Future<SyncPushResult> pushOperation({
    required String ownerId,
    required OutboxEntry entry,
  }) async {
    try {
      // Idempotency guard: if already recorded as accepted, return immediately.
      final existing = await _client
          .from('processed_operations')
          .select('status, result_code, result_message')
          .eq('owner_id', ownerId)
          .eq('operation_id', entry.operationId)
          .maybeSingle();

      if (existing != null) {
        final status = existing['status'] as String?;
        if (status == 'accepted') {
          return const SyncPushResult(outcome: SyncPushOutcome.accepted);
        }
        if (status == 'rejected') {
          return SyncPushResult(
            outcome: SyncPushOutcome.rejected,
            errorCode: existing['result_code'] as String?,
            errorMessage: existing['result_message'] as String?,
          );
        }
      }

      final payload = jsonDecode(entry.payloadJson) as Map<String, dynamic>;
      await _ensureStarterReferences(ownerId, payload);

      switch (entry.aggregateType) {
        case 'ingredient':
          await _pushIngredient(ownerId, entry, payload);
        case 'pantry_lot':
          await _pushPantryLot(ownerId, entry, payload);
        case 'recipe':
          await _pushRecipe(ownerId, entry, payload);
        case 'meal_entry':
          await _pushMealEntry(ownerId, entry, payload);
        case 'cooking_event':
          return await _pushCookingEventRpc(entry, payload);
        default:
          return SyncPushResult(
            outcome: SyncPushOutcome.rejected,
            errorCode: 'unsupported_aggregate',
            errorMessage:
                'Loại thao tác ${entry.aggregateType} chưa hỗ trợ đồng bộ.',
          );
      }

      await _client.from('processed_operations').upsert({
        'operation_id': entry.operationId,
        'owner_id': ownerId,
        'aggregate_type': entry.aggregateType,
        'aggregate_id': entry.aggregateId,
        'operation_type': entry.operationType,
        'status': 'accepted',
      });

      return const SyncPushResult(outcome: SyncPushOutcome.accepted);
    } on sb.AuthException catch (e) {
      return SyncPushResult(
        outcome: SyncPushOutcome.unauthorized,
        errorCode: e.statusCode ?? 'unauthorized',
        errorMessage: e.message,
      );
    } on sb.PostgrestException catch (e) {
      if (e.code == 'PGRST301' || e.message.toLowerCase().contains('jwt')) {
        return SyncPushResult(
          outcome: SyncPushOutcome.unauthorized,
          errorCode: e.code ?? 'jwt_expired',
          errorMessage: e.message,
        );
      }
      return SyncPushResult(
        outcome: SyncPushOutcome.rejected,
        errorCode: e.code ?? 'postgrest_error',
        errorMessage: e.message,
      );
    } on SocketException catch (e) {
      return SyncPushResult(
        outcome: SyncPushOutcome.unknownNetworkError,
        errorCode: 'socket_error',
        errorMessage: e.message,
      );
    } on TimeoutException catch (e) {
      return SyncPushResult(
        outcome: SyncPushOutcome.unknownNetworkError,
        errorCode: 'timeout',
        errorMessage: e.message ?? 'Hết thời gian chờ đồng bộ.',
      );
    } catch (e) {
      return SyncPushResult(
        outcome: SyncPushOutcome.unknownNetworkError,
        errorCode: 'network_unknown',
        errorMessage: e.toString(),
      );
    }
  }

  Future<void> _pushIngredient(
    String ownerId,
    OutboxEntry entry,
    Map<String, dynamic> payload,
  ) async {
    await _client.from('ingredients').upsert({
      'id': entry.aggregateId,
      'owner_id': ownerId,
      'name': payload['name'],
      'normalized_name': payload['normalizedName'],
      'unit_group': payload['unitGroup'],
      'default_unit': payload['defaultUnit'],
      'is_starter_catalog': payload['isStarterCatalog'] ?? false,
      'is_deleted': payload['isDeleted'] ?? false,
    });
  }

  // Starter IDs are created locally without outbox operations. Upload any
  // referenced seeds before writing rows whose foreign keys require them.
  Future<void> _ensureStarterReferences(
    String ownerId,
    Map<String, dynamic> payload,
  ) async {
    final references = <String?>{
      payload['ingredientId'] as String?,
      for (final item in payload['ingredients'] as List? ?? const [])
        (item as Map)['ingredientId'] as String?,
    };
    final seeds = StarterIngredientCatalog.items.where(
      (seed) => references.contains('starter_${ownerId}_${seed.key}'),
    );
    if (seeds.isEmpty) return;
    await _client
        .from('ingredients')
        .upsert(
          seeds
              .map(
                (seed) => {
                  'id': 'starter_${ownerId}_${seed.key}',
                  'owner_id': ownerId,
                  'name': seed.name,
                  'normalized_name': Ingredient.normalizeName(seed.name),
                  'unit_group': seed.unitGroup.name,
                  'default_unit': seed.defaultUnit.code,
                  'is_starter_catalog': true,
                },
              )
              .toList(),
          onConflict: 'id',
          ignoreDuplicates: true,
        );
  }

  Future<void> _pushPantryLot(
    String ownerId,
    OutboxEntry entry,
    Map<String, dynamic> payload,
  ) async {
    if (entry.operationType == OutboxOperationTypes.softDelete) {
      await _client
          .from('pantry_lots')
          .update({'is_deleted': true})
          .eq('owner_id', ownerId)
          .eq('id', entry.aggregateId);
      return;
    }

    if (entry.operationType == OutboxOperationTypes.stockAdjust) {
      final updatePayload = <String, dynamic>{
        'quantity_millis': payload['quantityMillis'],
      };
      if (payload.containsKey('unit')) {
        updatePayload['unit'] = payload['unit'];
      }
      if (payload.containsKey('expiryDateIso')) {
        updatePayload['expiry_date_iso'] = payload['expiryDateIso'];
      }
      await _client
          .from('pantry_lots')
          .update(updatePayload)
          .eq('owner_id', ownerId)
          .eq('id', entry.aggregateId);
      return;
    }

    await _client.from('pantry_lots').upsert({
      'id': entry.aggregateId,
      'owner_id': ownerId,
      'ingredient_id': payload['ingredientId'],
      'quantity_millis': payload['quantityMillis'],
      'unit': payload['unit'],
      'expiry_date_iso': payload['expiryDateIso'],
      'is_deleted': false,
    });
  }

  Future<void> _pushRecipe(
    String ownerId,
    OutboxEntry entry,
    Map<String, dynamic> payload,
  ) async {
    if (entry.operationType == OutboxOperationTypes.softDelete) {
      await _client
          .from('recipes')
          .update({'is_deleted': true})
          .eq('owner_id', ownerId)
          .eq('id', entry.aggregateId);
      return;
    }

    if (payload.containsKey('isFavorite') && !payload.containsKey('name')) {
      await _client
          .from('recipes')
          .update({'is_favorite': payload['isFavorite']})
          .eq('owner_id', ownerId)
          .eq('id', entry.aggregateId);
      return;
    }

    await _client.from('recipes').upsert({
      'id': entry.aggregateId,
      'owner_id': ownerId,
      'name': payload['name'],
      'base_servings': payload['baseServings'],
      'estimated_minutes': payload['estimatedMinutes'],
      'is_favorite': payload['isFavorite'] ?? false,
      'source': payload['source'],
      'is_deleted': false,
    });

    await _client
        .from('recipe_ingredients')
        .delete()
        .eq('owner_id', ownerId)
        .eq('recipe_id', entry.aggregateId);
    await _client
        .from('recipe_steps')
        .delete()
        .eq('owner_id', ownerId)
        .eq('recipe_id', entry.aggregateId);

    final ingredients = (payload['ingredients'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>();
    if (ingredients.isNotEmpty) {
      await _client
          .from('recipe_ingredients')
          .insert(
            ingredients
                .map(
                  (i) => {
                    'id': i['id'],
                    'owner_id': ownerId,
                    'recipe_id': entry.aggregateId,
                    'ingredient_id': i['ingredientId'],
                    'display_name': i['displayName'],
                    'quantity_millis': i['quantityMillis'],
                    'unit': i['unit'],
                    'is_optional': i['isOptional'] ?? false,
                    'note': i['note'],
                    'sort_order': i['sortOrder'] ?? 0,
                  },
                )
                .toList(growable: false),
          );
    }

    final steps = (payload['steps'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>();
    if (steps.isNotEmpty) {
      await _client
          .from('recipe_steps')
          .insert(
            steps
                .map(
                  (s) => {
                    'id': s['id'],
                    'owner_id': ownerId,
                    'recipe_id': entry.aggregateId,
                    'step_number': s['stepNumber'],
                    'instruction': s['instruction'],
                  },
                )
                .toList(growable: false),
          );
    }
  }

  Future<void> _pushMealEntry(
    String ownerId,
    OutboxEntry entry,
    Map<String, dynamic> payload,
  ) async {
    if (entry.operationType == OutboxOperationTypes.softDelete) {
      await _client
          .from('meal_entries')
          .update({'is_deleted': true})
          .eq('owner_id', ownerId)
          .eq('id', entry.aggregateId);
      return;
    }

    if (payload.containsKey('plannedServings') &&
        !payload.containsKey('snapshotJson')) {
      await _client
          .from('meal_entries')
          .update({'planned_servings': payload['plannedServings']})
          .eq('owner_id', ownerId)
          .eq('id', entry.aggregateId);
      return;
    }

    await _client.from('meal_entries').upsert({
      'id': entry.aggregateId,
      'owner_id': ownerId,
      'meal_date_iso': payload['mealDateIso'],
      'meal_slot': payload['mealSlot'],
      'planned_servings': payload['plannedServings'],
      'source_recipe_id': payload['sourceRecipeId'],
      'snapshot_json': jsonDecode(payload['snapshotJson'] as String),
      'cooking_status': 'planned',
      'is_deleted': false,
    });
  }

  Future<SyncPushResult> _pushCookingEventRpc(
    OutboxEntry entry,
    Map<String, dynamic> payload,
  ) async {
    final dynamic rpcRes;
    if (entry.operationType == OutboxOperationTypes.cookConfirm) {
      rpcRes = await _client.rpc(
        'rpc_sync_cook_confirm',
        params: {
          'p_operation_id': entry.operationId,
          'p_meal_entry_id': payload['mealEntryId'],
          'p_actual_usages': payload['actualUsages'] ?? const [],
          'p_lot_allocations': payload['lotAllocations'] ?? const [],
        },
      );
    } else if (entry.operationType == OutboxOperationTypes.cookUndo) {
      rpcRes = await _client.rpc(
        'rpc_sync_cook_undo',
        params: {
          'p_operation_id': entry.operationId,
          'p_cooking_event_id': payload['cookingEventId'],
          'p_meal_entry_id': payload['mealEntryId'],
        },
      );
    } else {
      return SyncPushResult(
        outcome: SyncPushOutcome.rejected,
        errorCode: 'unsupported_operation',
        errorMessage: 'Không hỗ trợ thao tác ${entry.operationType}.',
      );
    }

    final map = rpcRes is Map<String, dynamic>
        ? rpcRes
        : Map<String, dynamic>.from(rpcRes as Map);
    final status = map['status'] as String?;
    if (status == 'accepted') {
      return const SyncPushResult(outcome: SyncPushOutcome.accepted);
    }
    return SyncPushResult(
      outcome: SyncPushOutcome.rejected,
      errorCode: map['result_code'] as String? ?? 'server_rejected',
      errorMessage: map['result_message'] as String? ?? 'Thao tác bị từ chối.',
    );
  }

  @override
  Future<SyncPullBundle> pullChanges({
    required String ownerId,
    String? cursorIso,
  }) async {
    final ingredients = await _pullTable('ingredients', ownerId, cursorIso);
    final pantryLots = await _pullTable('pantry_lots', ownerId, cursorIso);
    final recipes = await _pullTable('recipes', ownerId, cursorIso);
    final mealEntries = await _pullTable('meal_entries', ownerId, cursorIso);
    final cookingEvents = await _pullTable(
      'cooking_events',
      ownerId,
      cursorIso,
    );
    final processedOperations = List<Map<String, dynamic>>.from(
      await _client
          .from('processed_operations')
          .select()
          .eq('owner_id', ownerId),
    );

    final recipeIds = recipes
        .map((r) => r['id'] as String)
        .toList(growable: false);
    final recipeIngredients = recipeIds.isEmpty
        ? const <Map<String, dynamic>>[]
        : List<Map<String, dynamic>>.from(
            await _client
                .from('recipe_ingredients')
                .select()
                .eq('owner_id', ownerId)
                .inFilter('recipe_id', recipeIds),
          );
    final recipeSteps = recipeIds.isEmpty
        ? const <Map<String, dynamic>>[]
        : List<Map<String, dynamic>>.from(
            await _client
                .from('recipe_steps')
                .select()
                .eq('owner_id', ownerId)
                .inFilter('recipe_id', recipeIds),
          );

    final nextCursor =
        _maxUpdatedAt([
          ...ingredients,
          ...pantryLots,
          ...recipes,
          ...mealEntries,
          ...cookingEvents,
        ]) ??
        cursorIso;

    return SyncPullBundle(
      ingredients: ingredients,
      pantryLots: pantryLots,
      recipes: recipes,
      recipeIngredients: recipeIngredients,
      recipeSteps: recipeSteps,
      mealEntries: mealEntries,
      cookingEvents: cookingEvents,
      processedOperations: processedOperations,
      nextCursorIso: nextCursor,
    );
  }

  Future<List<Map<String, dynamic>>> _pullTable(
    String table,
    String ownerId,
    String? cursorIso,
  ) async {
    var query = _client.from(table).select().eq('owner_id', ownerId);
    if (cursorIso != null) {
      query = query.gt('updated_at', cursorIso);
    }
    final rows = await query.order('updated_at', ascending: true);
    return List<Map<String, dynamic>>.from(rows);
  }

  String? _maxUpdatedAt(List<Map<String, dynamic>> rows) {
    DateTime? latest;
    String? latestRaw;
    for (final row in rows) {
      final raw = row['updated_at'] as String?;
      if (raw == null) continue;
      final parsed = DateTime.tryParse(raw);
      if (parsed == null) continue;
      if (latest == null || parsed.isAfter(latest)) {
        latest = parsed;
        latestRaw = raw;
      }
    }
    return latestRaw;
  }
}

class _NoopSyncRemoteGateway implements SyncRemoteGateway {
  @override
  Future<SyncPullBundle> pullChanges({
    required String ownerId,
    String? cursorIso,
  }) async {
    return const SyncPullBundle(
      ingredients: [],
      pantryLots: [],
      recipes: [],
      recipeIngredients: [],
      recipeSteps: [],
      mealEntries: [],
    );
  }

  @override
  Future<SyncPushResult> pushOperation({
    required String ownerId,
    required OutboxEntry entry,
  }) async {
    return const SyncPushResult(
      outcome: SyncPushOutcome.unknownNetworkError,
      errorCode: 'supabase_not_configured',
      errorMessage: 'Chưa cấu hình Supabase để đồng bộ.',
    );
  }
}

/// Provides the active [SyncRemoteGateway] for pushing and pulling sync deltas.
final syncRemoteGatewayProvider = Provider<SyncRemoteGateway>((ref) {
  if (SupabaseConfig.isConfigured) {
    return SupabaseSyncGateway(sb.Supabase.instance.client);
  }
  return _NoopSyncRemoteGateway();
});
