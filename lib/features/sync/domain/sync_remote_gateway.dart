import '../../sync/domain/outbox_entry.dart';

enum SyncRunState { idle, syncing, error, needsAttention }

enum SyncPushOutcome { accepted, unknownNetworkError, unauthorized, rejected }

/// Result of attempting to push a single [OutboxEntry] to the server.
class SyncPushResult {
  const SyncPushResult({
    required this.outcome,
    this.serverVersion,
    this.errorCode,
    this.errorMessage,
  });

  final SyncPushOutcome outcome;
  final int? serverVersion;
  final String? errorCode;
  final String? errorMessage;
}

/// Incremental server snapshot returned by [SyncRemoteGateway.pullChanges].
class SyncPullBundle {
  const SyncPullBundle({
    required this.ingredients,
    required this.pantryLots,
    required this.recipes,
    required this.recipeIngredients,
    required this.recipeSteps,
    required this.mealEntries,
    this.cookingEvents = const [],
    this.processedOperations = const [],
    this.nextCursorIso,
  });

  final List<Map<String, dynamic>> ingredients;
  final List<Map<String, dynamic>> pantryLots;
  final List<Map<String, dynamic>> recipes;
  final List<Map<String, dynamic>> recipeIngredients;
  final List<Map<String, dynamic>> recipeSteps;
  final List<Map<String, dynamic>> mealEntries;
  final List<Map<String, dynamic>> cookingEvents;
  final List<Map<String, dynamic>> processedOperations;
  final String? nextCursorIso;

  bool get isEmpty =>
      ingredients.isEmpty &&
      pantryLots.isEmpty &&
      recipes.isEmpty &&
      recipeIngredients.isEmpty &&
      recipeSteps.isEmpty &&
      mealEntries.isEmpty &&
      cookingEvents.isEmpty &&
      processedOperations.isEmpty;
}

/// Remote transport abstraction for idempotent outbox push and cursor pull.
abstract interface class SyncRemoteGateway {
  Future<SyncPushResult> pushOperation({
    required String ownerId,
    required OutboxEntry entry,
  });

  Future<SyncPullBundle> pullChanges({
    required String ownerId,
    String? cursorIso,
  });
}

/// Observable summary of the active owner's sync state.
class SyncStatusSnapshot {
  const SyncStatusSnapshot({
    required this.runState,
    required this.pendingCount,
    required this.unknownResultCount,
    required this.rejectedCount,
    this.lastSyncedAtUtc,
    this.lastErrorMessage,
  });

  final SyncRunState runState;
  final int pendingCount;
  final int unknownResultCount;
  final int rejectedCount;
  final DateTime? lastSyncedAtUtc;
  final String? lastErrorMessage;

  int get totalUnsynced => pendingCount + unknownResultCount;
}
