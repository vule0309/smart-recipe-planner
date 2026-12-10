import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ownership/owner_context.dart';
import '../../core/ownership/owner_context_notifier.dart';
import '../../features/ai_suggestions/presentation/ai_placeholder_page.dart';
import '../../features/auth/presentation/auth_page.dart';
import '../../features/meal_plans/presentation/meal_plan_page.dart';
import '../../features/pantry/presentation/pantry_page.dart';
import '../../features/recipes/presentation/recipes_page.dart';
import '../../features/settings/presentation/settings_page.dart';
import '../navigation/app_shell_scaffold.dart';

/// Route paths used across the application.
abstract final class AppRoutes {
  static const String auth = '/auth';
  static const String pantry = '/pantry';
  static const String ai = '/ai';
  static const String recipes = '/recipes';
  static const String mealPlan = '/meal-plan';
  static const String settings = '/settings';
}

final _rootNavigatorKey = GlobalKey<NavigatorState>();

class _OwnerRefreshNotifier extends ChangeNotifier {
  void notify() => notifyListeners();
}

final appRouterProvider = Provider<GoRouter>((ref) {
  final refreshNotifier = _OwnerRefreshNotifier();
  ref.listen<OwnerContext?>(ownerContextProvider, (_, _) {
    refreshNotifier.notify();
  });
  ref.onDispose(refreshNotifier.dispose);

  return GoRouter(
    navigatorKey: _rootNavigatorKey,
    initialLocation: AppRoutes.pantry,
    refreshListenable: refreshNotifier,
    redirect: (context, state) {
      final owner = ref.read(ownerContextProvider);
      final isAuthRoute = state.matchedLocation == AppRoutes.auth;

      if (owner == null && !isAuthRoute) {
        return AppRoutes.auth;
      }
      if (owner != null && isAuthRoute) {
        return AppRoutes.pantry;
      }
      return null;
    },
    routes: [
      GoRoute(
        path: AppRoutes.auth,
        builder: (context, state) => const AuthPage(),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return AppShellScaffold(navigationShell: navigationShell);
        },
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.pantry,
                builder: (context, state) => const PantryPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.ai,
                builder: (context, state) => const AiPlaceholderPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.recipes,
                builder: (context, state) => const RecipesPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.mealPlan,
                builder: (context, state) => const MealPlanPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.settings,
                builder: (context, state) => const SettingsPage(),
              ),
            ],
          ),
        ],
      ),
    ],
  );
});
