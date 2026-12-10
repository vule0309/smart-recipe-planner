import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/auth/presentation/auth_controller.dart';
import '../config/supabase_config.dart';
import '../errors/app_failure.dart';
import 'owner_context.dart';

/// Holds and broadcasts the active [OwnerContext] derived from [authSessionProvider].
///
/// When Supabase is not configured in debug mode, falls back to an isolated
/// [OwnerContext.devFixture] so local flows can be exercised without cloud keys.
/// In release mode or when Supabase is configured, requires a real session.
class OwnerContextNotifier extends Notifier<OwnerContext?>
    implements OwnerContextProvider {
  final StreamController<OwnerContext?> _controller =
      StreamController<OwnerContext?>.broadcast();

  @override
  OwnerContext? build() {
    ref.onDispose(_controller.close);
    final session = ref.watch(authSessionProvider).value;
    if (session != null) {
      return OwnerContext.authenticated(ownerId: session.userId);
    }
    if (!SupabaseConfig.isConfigured && kDebugMode) {
      return OwnerContext.devFixture();
    }
    return null;
  }

  @override
  OwnerContext? get currentOwner => state;

  @override
  OwnerContext requireOwner() {
    final owner = state;
    if (owner == null) {
      throw const OwnerRequiredFailure();
    }
    return owner;
  }

  @override
  Stream<OwnerContext?> watchOwner() => _controller.stream;

  void setOwner(OwnerContext? owner) {
    state = owner;
    if (!_controller.isClosed) {
      _controller.add(owner);
    }
  }
}

final ownerContextProvider =
    NotifierProvider<OwnerContextNotifier, OwnerContext?>(
      OwnerContextNotifier.new,
    );
