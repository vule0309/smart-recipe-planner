import '../../../core/ownership/owner_context.dart';
import 'outbox_entry.dart';
import 'outbox_repository.dart';
import 'sync_remote_gateway.dart';

/// Local persistence callback applying pulled remote rows and advancing the
/// owner's sync cursor inside a single database transaction.
typedef ApplyPullCallback = Future<void> Function({
  required String ownerId,
  required SyncPullBundle bundle,
  required Set<String> activeLocalAggregateIds,
});

typedef ReadCursorCallback = Future<String?> Function(String ownerId);

typedef OnOperationRejectedCallback = Future<void> Function({
  required String ownerId,
  required OutboxEntry entry,
});

/// Coordinates idempotent dependency-ordered outbox push and cursor-based pull.
class SyncEngine {
  SyncEngine({
    required this._outboxRepository,
    required this._remoteGateway,
    required this._readCursor,
    required this._applyPull,
    this._onOperationRejected,
  });

  final OutboxRepository _outboxRepository;
  final SyncRemoteGateway _remoteGateway;
  final ReadCursorCallback _readCursor;
  final ApplyPullCallback _applyPull;
  final OnOperationRejectedCallback? _onOperationRejected;

  Future<SyncStatusSnapshot> synchronize(OwnerContext? owner) async {
    if (owner == null || !owner.isSyncEligible) {
      return const SyncStatusSnapshot(
        runState: SyncRunState.idle,
        pendingCount: 0,
        unknownResultCount: 0,
        rejectedCount: 0,
      );
    }

    final allEntries = await _outboxRepository.listAll();
    final byId = {for (final e in allEntries) e.operationId: e};
    final queue = allEntries
        .where(
          (e) =>
              e.status == OutboxStatus.pending ||
              e.status == OutboxStatus.unknownResult ||
              e.status == OutboxStatus.sending,
        )
        .toList(growable: false);

    String? errorMessage;
    var hasNetworkError = false;

    for (final entry in queue) {
      final depId = entry.dependsOnOperationId;
      if (depId != null) {
        final dep = byId[depId];
        if (dep != null &&
            dep.status != OutboxStatus.accepted &&
            dep.status != OutboxStatus.resolved) {
          // Do not push child/dependent operation before parent is accepted.
          continue;
        }
      }

      await _outboxRepository.markStatus(
        operationId: entry.operationId,
        status: OutboxStatus.sending,
      );

      final result = await _remoteGateway.pushOperation(
        ownerId: owner.ownerId,
        entry: entry,
      );

      switch (result.outcome) {
        case SyncPushOutcome.accepted:
          await _outboxRepository.markStatus(
            operationId: entry.operationId,
            status: OutboxStatus.accepted,
          );
          byId[entry.operationId] = _copyWithStatus(
            entry,
            OutboxStatus.accepted,
          );
        case SyncPushOutcome.unknownNetworkError:
          hasNetworkError = true;
          errorMessage ??=
              result.errorMessage ?? 'Mất kết nối hoặc hết thời gian chờ.';
          await _outboxRepository.markStatus(
            operationId: entry.operationId,
            status: OutboxStatus.unknownResult,
            errorCode: result.errorCode ?? 'network_unknown',
            errorMessage: errorMessage,
            retryCount: entry.retryCount + 1,
          );
        case SyncPushOutcome.unauthorized:
          // Preserve queue across expired tokens; revert sending -> pending.
          await _outboxRepository.markStatus(
            operationId: entry.operationId,
            status: OutboxStatus.pending,
            errorCode: result.errorCode ?? 'unauthorized',
            errorMessage: result.errorMessage ?? 'Phiên đăng nhập đã hết hạn.',
          );
          return _buildSnapshot(
            await _outboxRepository.listAll(),
            runState: SyncRunState.error,
            errorMessage: result.errorMessage ?? 'Phiên đăng nhập đã hết hạn.',
          );
        case SyncPushOutcome.rejected:
          await _outboxRepository.markStatus(
            operationId: entry.operationId,
            status: OutboxStatus.rejected,
            errorCode: result.errorCode ?? 'server_rejected',
            errorMessage: result.errorMessage ?? 'Thao tác bị máy chủ từ chối.',
          );
          final rejectedEntry = _copyWithStatus(entry, OutboxStatus.rejected);
          byId[entry.operationId] = rejectedEntry;
          await _onOperationRejected?.call(
            ownerId: owner.ownerId,
            entry: rejectedEntry,
          );
      }
    }

    try {
      final cursorIso = await _readCursor(owner.ownerId);
      final bundle = await _remoteGateway.pullChanges(
        ownerId: owner.ownerId,
        cursorIso: cursorIso,
      );
      final refreshed = await _outboxRepository.listAll();
      final activeLocalAggregateIds = refreshed
          .where(
            (e) =>
                e.status == OutboxStatus.pending ||
                e.status == OutboxStatus.sending ||
                e.status == OutboxStatus.unknownResult,
          )
          .map((e) => e.aggregateId)
          .toSet();

      await _applyPull(
        ownerId: owner.ownerId,
        bundle: bundle,
        activeLocalAggregateIds: activeLocalAggregateIds,
      );
    } catch (e) {
      hasNetworkError = true;
      errorMessage ??= 'Không thể tải dữ liệu đồng bộ: $e';
    }

    final finalEntries = await _outboxRepository.listAll();
    final rejectedCount = finalEntries
        .where((e) => e.status == OutboxStatus.rejected)
        .length;

    final SyncRunState runState;
    if (rejectedCount > 0) {
      runState = SyncRunState.needsAttention;
    } else if (hasNetworkError) {
      runState = SyncRunState.error;
    } else {
      runState = SyncRunState.idle;
    }

    return _buildSnapshot(
      finalEntries,
      runState: runState,
      lastSyncedAtUtc: hasNetworkError ? null : DateTime.now().toUtc(),
      errorMessage: errorMessage,
    );
  }

  SyncStatusSnapshot _buildSnapshot(
    List<OutboxEntry> entries, {
    required SyncRunState runState,
    DateTime? lastSyncedAtUtc,
    String? errorMessage,
  }) {
    final pendingCount = entries
        .where(
          (e) =>
              e.status == OutboxStatus.pending ||
              e.status == OutboxStatus.sending,
        )
        .length;
    final unknownResultCount = entries
        .where((e) => e.status == OutboxStatus.unknownResult)
        .length;
    final rejectedCount = entries
        .where((e) => e.status == OutboxStatus.rejected)
        .length;

    return SyncStatusSnapshot(
      runState: runState,
      pendingCount: pendingCount,
      unknownResultCount: unknownResultCount,
      rejectedCount: rejectedCount,
      lastSyncedAtUtc: lastSyncedAtUtc,
      lastErrorMessage: errorMessage,
    );
  }

  OutboxEntry _copyWithStatus(OutboxEntry entry, OutboxStatus status) {
    return OutboxEntry(
      operationId: entry.operationId,
      ownerId: entry.ownerId,
      aggregateType: entry.aggregateType,
      aggregateId: entry.aggregateId,
      operationType: entry.operationType,
      payloadVersion: entry.payloadVersion,
      payloadJson: entry.payloadJson,
      baseVersion: entry.baseVersion,
      dependsOnOperationId: entry.dependsOnOperationId,
      status: status,
      retryCount: entry.retryCount,
      errorCode: entry.errorCode,
      errorMessage: entry.errorMessage,
      createdAtUtc: entry.createdAtUtc,
      updatedAtUtc: entry.updatedAtUtc,
    );
  }
}
