import 'outbox_entry.dart';

/// Local outbox persistence contract used by repositories and sync engine.
abstract interface class OutboxRepository {
  Future<OutboxEntry> enqueue(NewOutboxOperation operation);

  Future<List<OutboxEntry>> listPending();

  Future<List<OutboxEntry>> listAll({OutboxStatus? status});

  Future<OutboxEntry?> findByOperationId(String operationId);

  Future<void> markStatus({
    required String operationId,
    required OutboxStatus status,
    String? errorCode,
    String? errorMessage,
    int? retryCount,
  });

  Stream<List<OutboxEntry>> watchAll();
}
