import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../../core/config/supabase_config.dart';
import '../../../core/errors/app_failure.dart';
import '../domain/auth_repository.dart';
import '../domain/auth_session.dart';

/// Supabase-backed [AuthRepository] supporting cached offline sessions.
class SupabaseAuthRepository implements AuthRepository {
  SupabaseAuthRepository(this._client);

  final sb.SupabaseClient _client;

  @override
  AuthSession? get currentSession => _mapSession(_client.auth.currentSession);

  @override
  Stream<AuthSession?> watchSession() {
    return _client.auth.onAuthStateChange.map(
      (event) => _mapSession(event.session),
    );
  }

  @override
  Future<AuthSession> signIn({
    required String email,
    required String password,
  }) async {
    try {
      final response = await _client.auth.signInWithPassword(
        email: email.trim(),
        password: password,
      );
      final mapped = _mapSession(response.session);
      if (mapped == null) {
        throw const UnauthorizedFailure(
          'Đăng nhập không trả về phiên hợp lệ.',
          code: 'missing_session',
        );
      }
      return mapped;
    } on sb.AuthException catch (e) {
      throw UnauthorizedFailure(e.message, code: e.statusCode);
    } catch (e) {
      if (e is AppFailure) rethrow;
      throw NetworkUnknownFailure('Không thể kết nối máy chủ đăng nhập: $e');
    }
  }

  @override
  Future<AuthSession> signUp({
    required String email,
    required String password,
  }) async {
    try {
      final response = await _client.auth.signUp(
        email: email.trim(),
        password: password,
      );
      final mapped = _mapSession(response.session);
      if (mapped == null) {
        throw const UnauthorizedFailure(
          'Đã tạo tài khoản; vui lòng xác nhận email trước khi đăng nhập.',
          code: 'email_confirmation_required',
        );
      }
      return mapped;
    } on sb.AuthException catch (e) {
      throw UnauthorizedFailure(e.message, code: e.statusCode);
    } catch (e) {
      if (e is AppFailure) rethrow;
      throw NetworkUnknownFailure('Không thể kết nối máy chủ đăng ký: $e');
    }
  }

  @override
  Future<void> signOut() async {
    await _client.auth.signOut();
  }

  AuthSession? _mapSession(sb.Session? session) {
    final user = session?.user;
    if (user == null) return null;
    return AuthSession(userId: user.id, email: user.email ?? '');
  }
}

/// Fallback [AuthRepository] used when Supabase credentials are not configured.
class UnconfiguredAuthRepository implements AuthRepository {
  final _controller = StreamController<AuthSession?>.broadcast();

  @override
  AuthSession? get currentSession => null;

  @override
  Stream<AuthSession?> watchSession() => _controller.stream;

  @override
  Future<AuthSession> signIn({
    required String email,
    required String password,
  }) async {
    throw const ValidationFailure(
      'Chưa cấu hình SUPABASE_URL và SUPABASE_ANON_KEY để đăng nhập.',
      code: 'supabase_not_configured',
    );
  }

  @override
  Future<AuthSession> signUp({
    required String email,
    required String password,
  }) async {
    throw const ValidationFailure(
      'Chưa cấu hình SUPABASE_URL và SUPABASE_ANON_KEY để đăng ký.',
      code: 'supabase_not_configured',
    );
  }

  @override
  Future<void> signOut() async {}

  void dispose() {
    _controller.close();
  }
}

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  if (SupabaseConfig.isConfigured) {
    return SupabaseAuthRepository(sb.Supabase.instance.client);
  }
  final unconfigured = UnconfiguredAuthRepository();
  ref.onDispose(unconfigured.dispose);
  return unconfigured;
});
