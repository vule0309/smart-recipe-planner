import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/ai_suggestions/presentation/ai_placeholder_page.dart';
import '../../features/meal_plans/presentation/meal_plan_placeholder_page.dart';
import '../../features/pantry/presentation/pantry_placeholder_page.dart';
import '../../features/recipes/presentation/recipes_placeholder_page.dart';
import '../../features/settings/presentation/settings_page.dart';
import '../navigation/app_shell_scaffold.dart';

/// Route paths used across the application.
abstract final class AppRoutes {
  static const String pantry = '/pantry';
  static const String ai = '/ai';
  static const String recipes = '/recipes';
  static const String mealPlan = '/meal-plan';
  static const String settings = '/settings';
}

final _rootNavigatorKey = GlobalKey<NavigatorState>();

final appRouterProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    navigatorKey: _rootNavigatorKey,
    initialLocation: AppRoutes.pantry,
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return AppShellScaffold(navigationShell: navigationShell);
        },
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.pantry,
                builder: (context, state) => const PantryPlaceholderPage(),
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
                builder: (context, state) => const RecipesPlaceholderPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.mealPlan,
                builder: (context, state) => const MealPlanPlaceholderPage(),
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
