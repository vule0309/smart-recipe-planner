import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_provider.dart';
import '../../../core/ownership/owner_context_notifier.dart';
import '../../meal_plans/domain/cooking_event.dart';
import '../data/drift_outbox_repository.dart';
import '../data/drift_sync_reconciliation_repository.dart';
import '../data/drift_sync_store.dart';
import '../data/supabase_sync_gateway.dart' show syncRemoteGatewayProvider;
import '../domain/outbox_entry.dart';
import '../domain/sync_conflict.dart';
import '../domain/sync_engine.dart';
import '../domain/sync_remote_gateway.dart';

export '../data/supabase_sync_gateway.dart' show syncRemoteGatewayProvider;

final syncEngineProvider = Provider<SyncEngine>((ref) {
  final db = ref.watch(appDatabaseProvider);
  final store = DriftSyncStore(db);
  return SyncEngine(
    outboxRepository: ref.watch(outboxRepositoryProvider),
    remoteGateway: ref.watch(syncRemoteGatewayProvider),
    readCursor: store.readCursor,
    applyPull: store.applyPull,
    onOperationRejected: store.reconcileRejectedOperation,
  );
});

/// Streams the active owner's outbox records for live sync status indicators.
final outboxEntriesStreamProvider = StreamProvider<List<OutboxEntry>>((ref) {
  final owner = ref.watch(ownerContextProvider);
  if (owner == null) {
    return Stream.value(const []);
  }
  return ref.watch(outboxRepositoryProvider).watchAll();
});

/// Coordinates manual and lifecycle-triggered synchronization runs.
class SyncController extends Notifier<SyncStatusSnapshot> {
  bool _isSyncing = false;

  @override
  SyncStatusSnapshot build() {
    final owner = ref.watch(ownerContextProvider);
    final entries = ref.watch(outboxEntriesStreamProvider).value ?? const [];

    final pendingCount = entries
        .where(
          (e) =>
              e.status == OutboxStatus.pending ||
              e.status == OutboxStatus.sending,
        )
        .length;
    final unknownCount = entries
        .where((e) => e.status == OutboxStatus.unknownResult)
        .length;
    final rejectedCount = entries
        .where((e) => e.status == OutboxStatus.rejected)
        .length;

    final runState = _isSyncing
        ? SyncRunState.syncing
        : (rejectedCount > 0
              ? SyncRunState.needsAttention
              : (unknownCount > 0 ? SyncRunState.error : SyncRunState.idle));

    if (owner == null || !owner.isSyncEligible) {
      return const SyncStatusSnapshot(
        runState: SyncRunState.idle,
        pendingCount: 0,
        unknownResultCount: 0,
        rejectedCount: 0,
      );
    }

    return SyncStatusSnapshot(
      runState: runState,
      pendingCount: pendingCount,
      unknownResultCount: unknownCount,
      rejectedCount: rejectedCount,
      lastSyncedAtUtc: stateOrNull?.lastSyncedAtUtc,
      lastErrorMessage: stateOrNull?.lastErrorMessage,
    );
  }

  Future<SyncStatusSnapshot> syncNow() async {
    final owner = ref.read(ownerContextProvider);
    if (owner == null || !owner.isSyncEligible || _isSyncing) {
      return state;
    }

    _isSyncing = true;
    state = SyncStatusSnapshot(
      runState: SyncRunState.syncing,
      pendingCount: state.pendingCount,
      unknownResultCount: state.unknownResultCount,
      rejectedCount: state.rejectedCount,
      lastSyncedAtUtc: state.lastSyncedAtUtc,
    );

    try {
      final store = DriftSyncStore(ref.read(appDatabaseProvider));
      await store.recoverRejectedRecipes(owner.ownerId);
      await store.prepareReferenceRepairs(owner);
      final engine = ref.read(syncEngineProvider);
      var result = await engine.synchronize(owner);
      if (await store.completeReferenceRepairs(owner.ownerId) > 0) {
        result = await engine.synchronize(owner);
      }
      state = result;
      return result;
    } finally {
      _isSyncing = false;
    }
  }

  Future<int> countUnsyncedChanges() async {
    final entries = await ref.read(outboxRepositoryProvider).listAll();
    return entries
        .where(
          (entry) =>
              entry.status != OutboxStatus.accepted &&
              entry.status != OutboxStatus.resolved,
        )
        .length;
  }

  Future<List<SyncConflictItem>> listConflicts() {
    return ref.read(syncReconciliationRepositoryProvider).listConflicts();
  }

  Future<void> cancelRejectedCooking(String operationId) {
    return ref
        .read(syncReconciliationRepositoryProvider)
        .cancelRejectedCooking(operationId);
  }

  Future<void> resubmitRejectedCooking({
    required String rejectedOperationId,
    required List<ActualIngredientUsage> adjustedUsages,
  }) {
    return ref
        .read(syncReconciliationRepositoryProvider)
        .resubmitRejectedCooking(
          rejectedOperationId: rejectedOperationId,
          adjustedUsages: adjustedUsages,
        );
  }
}

final syncControllerProvider =
    NotifierProvider<SyncController, SyncStatusSnapshot>(SyncController.new);
