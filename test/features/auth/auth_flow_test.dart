import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_recipe_planner/app/app.dart';
import 'package:smart_recipe_planner/core/database/app_database.dart';
import 'package:smart_recipe_planner/core/database/database_provider.dart';
import 'package:smart_recipe_planner/core/network/network_status_provider.dart';
import 'package:smart_recipe_planner/core/errors/app_failure.dart';
import 'package:smart_recipe_planner/core/ownership/owner_context.dart';
import 'package:smart_recipe_planner/core/ownership/owner_context_notifier.dart';
import 'package:smart_recipe_planner/features/auth/data/supabase_auth_repository.dart';
import 'package:smart_recipe_planner/features/auth/domain/auth_repository.dart';
import 'package:smart_recipe_planner/features/auth/domain/auth_session.dart';
import 'package:smart_recipe_planner/features/auth/presentation/auth_controller.dart';

class _FakeAuthRepository implements AuthRepository {
  AuthSession? _session;
  final _controller = StreamController<AuthSession?>.broadcast();

  @override
  AuthSession? get currentSession => _session;

  @override
  Stream<AuthSession?> watchSession() => _controller.stream;

  @override
  Future<AuthSession> signIn({
    required String email,
    required String password,
  }) async {
    _session = AuthSession(userId: 'user-a', email: email.trim());
    _controller.add(_session);
    return _session!;
  }

  @override
  Future<AuthSession> signUp({
    required String email,
    required String password,
  }) async {
    return signIn(email: email, password: password);
  }

  @override
  Future<void> signOut() async {
    _session = null;
    _controller.add(null);
  }

  void dispose() => _controller.close();
}

class _SessionOnlyOwnerNotifier extends OwnerContextNotifier {
  @override
  OwnerContext? build() {
    final session = ref.watch(authSessionProvider).value;
    if (session == null) return null;
    return OwnerContext.authenticated(ownerId: session.userId);
  }
}

void main() {
  test(
    'AuthController validates email/password and handles unconfigured Supabase',
    () async {
      final unconfigured = UnconfiguredAuthRepository();
      addTearDown(unconfigured.dispose);
      final controller = AuthController(unconfigured);

      final badEmail = await controller.signIn(
        email: 'not-an-email',
        password: 'password123',
      );
      expect(badEmail.failureOrNull, isA<ValidationFailure>());

      final shortPass = await controller.signUp(
        email: 'user@example.com',
        password: '123',
      );
      expect(shortPass.failureOrNull, isA<ValidationFailure>());

      final missingConfig = await controller.signIn(
        email: 'user@example.com',
        password: 'password123',
      );
      expect(missingConfig.failureOrNull?.code, 'supabase_not_configured');
    },
  );

  testWidgets(
    'routes unauthenticated user to AuthPage, signs in to Pantry, and signs out back to AuthPage',
    (WidgetTester tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      final fakeAuth = _FakeAuthRepository();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            networkStatusProvider.overrideWith((ref) => Stream.value(true)),
            appDatabaseProvider.overrideWithValue(db),
            authRepositoryProvider.overrideWithValue(fakeAuth),
            ownerContextProvider.overrideWith(_SessionOnlyOwnerNotifier.new),
          ],
          child: const SmartRecipeApp(),
        ),
      );
      await tester.pumpAndSettle();

      // Unauthenticated -> redirected to AuthPage.
      expect(find.text('Đăng nhập'), findsWidgets);

      await tester.enterText(find.byType(TextFormField).at(0), 'a@example.com');
      await tester.enterText(find.byType(TextFormField).at(1), 'secret123');
      await tester.tap(find.widgetWithText(FilledButton, 'Đăng nhập'));
      await tester.pumpAndSettle();

      // Authenticated -> redirected to PantryPage.
      expect(find.text('Kho nguyên liệu'), findsOneWidget);

      // Navigate to Thiết lập and sign out.
      await tester.tap(find.text('Thiết lập'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Đã đăng nhập: a@example.com'),
        findsOneWidget,
      );

      await tester.tap(find.text('Đăng xuất'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Đăng xuất'));
      await tester.pumpAndSettle();

      // Signed out -> redirected back to AuthPage.
      expect(find.widgetWithText(FilledButton, 'Đăng nhập'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
      fakeAuth.dispose();
      await tester.runAsync(db.close);
    },
  );
}
