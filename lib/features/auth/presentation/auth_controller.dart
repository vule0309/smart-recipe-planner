import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/errors/result.dart';
import '../data/supabase_auth_repository.dart';
import '../domain/auth_repository.dart';
import '../domain/auth_session.dart';

/// Streams the active [AuthSession], emitting the cached initial session first.
final authSessionProvider = StreamProvider<AuthSession?>((ref) async* {
  final repo = ref.watch(authRepositoryProvider);
  yield repo.currentSession;
  yield* repo.watchSession();
});

/// Presentation controller handling sign-in, sign-up, and sign-out actions.
class AuthController {
  AuthController(this._repository);

  final AuthRepository _repository;

  Future<Result<AuthSession>> signIn({
    required String email,
    required String password,
  }) async {
    if (email.trim().isEmpty || !email.contains('@')) {
      return const FailureResult(ValidationFailure('Email không hợp lệ.'));
    }
    if (password.length < 6) {
      return const FailureResult(
        ValidationFailure('Mật khẩu cần ít nhất 6 ký tự.'),
      );
    }
    try {
      final session = await _repository.signIn(
        email: email,
        password: password,
      );
      return Success(session);
    } on AppFailure catch (e) {
      return FailureResult(e);
    } catch (e) {
      return FailureResult(NetworkUnknownFailure('Đăng nhập thất bại: $e'));
    }
  }

  Future<Result<AuthSession>> signUp({
    required String email,
    required String password,
  }) async {
    if (email.trim().isEmpty || !email.contains('@')) {
      return const FailureResult(ValidationFailure('Email không hợp lệ.'));
    }
    if (password.length < 6) {
      return const FailureResult(
        ValidationFailure('Mật khẩu cần ít nhất 6 ký tự.'),
      );
    }
    try {
      final session = await _repository.signUp(
        email: email,
        password: password,
      );
      return Success(session);
    } on AppFailure catch (e) {
      return FailureResult(e);
    } catch (e) {
      return FailureResult(NetworkUnknownFailure('Đăng ký thất bại: $e'));
    }
  }

  Future<Result<void>> signOut() async {
    try {
      await _repository.signOut();
      return const Success(null);
    } on AppFailure catch (e) {
      return FailureResult(e);
    } catch (e) {
      return FailureResult(StorageFailure('Đăng xuất thất bại: $e'));
    }
  }
}

final authControllerProvider = Provider<AuthController>((ref) {
  return AuthController(ref.watch(authRepositoryProvider));
});
