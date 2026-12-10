import '../errors/app_failure.dart';

/// Distinguishes real authenticated accounts from isolated development fixtures.
enum OwnerKind { authenticated, devFixture }

/// Active data ownership context required for all local reads, writes, and outbox.
class OwnerContext {
  const OwnerContext._({required this.ownerId, required this.kind});

  factory OwnerContext.authenticated({required String ownerId}) {
    final trimmed = ownerId.trim();
    if (trimmed.isEmpty) {
      throw const ValidationFailure('ownerId không được để trống.');
    }
    return OwnerContext._(ownerId: trimmed, kind: OwnerKind.authenticated);
  }

  /// Development-only fixture owner; isolated locally and never synced to cloud.
  factory OwnerContext.devFixture({String ownerId = defaultDevFixtureOwnerId}) {
    final trimmed = ownerId.trim();
    if (trimmed.isEmpty) {
      throw const ValidationFailure('ownerId fixture không được để trống.');
    }
    return OwnerContext._(ownerId: trimmed, kind: OwnerKind.devFixture);
  }

  static const String defaultDevFixtureOwnerId = 'dev-fixture-owner';

  final String ownerId;
  final OwnerKind kind;

  /// Only authenticated owners may push/pull with Supabase.
  bool get isSyncEligible => kind == OwnerKind.authenticated;

  bool get isDevFixture => kind == OwnerKind.devFixture;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OwnerContext &&
          runtimeType == other.runtimeType &&
          ownerId == other.ownerId &&
          kind == other.kind;

  @override
  int get hashCode => Object.hash(ownerId, kind);
}

/// Provides the active [OwnerContext] for repositories and database operations.
abstract interface class OwnerContextProvider {
  OwnerContext? get currentOwner;

  /// Returns the active owner or throws [OwnerRequiredFailure].
  OwnerContext requireOwner();

  Stream<OwnerContext?> watchOwner();
}
