import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../errors/app_failure.dart';
import 'owner_context.dart';

/// Holds and broadcasts the active [OwnerContext].
///
/// In debug mode, defaults to an isolated dev-fixture owner so F01–F03 local
/// flows can be exercised before Auth (F04.1) is integrated. In release mode,
/// starts as `null` and blocks personal data writes until authenticated.
class OwnerContextNotifier extends Notifier<OwnerContext?>
    implements OwnerContextProvider {
  final StreamController<OwnerContext?> _controller =
      StreamController<OwnerContext?>.broadcast();

  @override
  OwnerContext? build() {
    ref.onDispose(_controller.close);
    return kDebugMode ? OwnerContext.devFixture() : null;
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
