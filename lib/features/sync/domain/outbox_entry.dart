/// Lifecycle states of a local outbox operation, separate from domain status.
enum OutboxStatus {
  /// Queued locally and waiting to be sent.
  pending,

  /// Currently being transmitted to the server.
  sending,

  /// Network/timeout error where server outcome is unknown; must query/retry same ID.
  unknownResult,

  /// Confirmed accepted by the server.
  accepted,

  /// Explicitly rejected by the server (e.g., stock conflict or stale base version).
  rejected,

  /// User or reconciliation flow has handled a rejected operation.
  resolved,
}

/// Standard operation types recorded in the local sync outbox.
abstract final class OutboxOperationTypes {
  static const String create = 'create';
  static const String update = 'update';
  static const String softDelete = 'soft_delete';
  static const String cookConfirm = 'cook_confirm';
  static const String cookUndo = 'cook_undo';
  static const String stockAdjust = 'stock_adjust';
}

/// Immutable outbox record representing a local change awaiting or tracking sync.
class OutboxEntry {
  const OutboxEntry({
    required this.operationId,
    required this.ownerId,
    required this.aggregateType,
    required this.aggregateId,
    required this.operationType,
    required this.payloadVersion,
    required this.payloadJson,
    required this.status,
    required this.retryCount,
    required this.createdAtUtc,
    required this.updatedAtUtc,
    this.baseVersion,
    this.dependsOnOperationId,
    this.errorCode,
    this.errorMessage,
  });

  /// Stable UUID v4 identifying this operation for idempotent server processing.
  final String operationId;
  final String ownerId;
  final String aggregateType;
  final String aggregateId;
  final String operationType;
  final int payloadVersion;
  final String payloadJson;

  /// Null when creating a new record that has no server version yet.
  final int? baseVersion;

  /// Optional parent/preceding operation ID that must be accepted first.
  final String? dependsOnOperationId;

  final OutboxStatus status;
  final int retryCount;
  final String? errorCode;
  final String? errorMessage;
  final DateTime createdAtUtc;
  final DateTime updatedAtUtc;
}

/// Input payload used to enqueue an outbox operation inside a local transaction.
class NewOutboxOperation {
  const NewOutboxOperation({
    required this.aggregateType,
    required this.aggregateId,
    required this.operationType,
    required this.payloadJson,
    this.operationId,
    this.payloadVersion = 1,
    this.baseVersion,
    this.dependsOnOperationId,
  });

  final String? operationId;
  final String aggregateType;
  final String aggregateId;
  final String operationType;
  final int payloadVersion;
  final String payloadJson;
  final int? baseVersion;
  final String? dependsOnOperationId;
}
