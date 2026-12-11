import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/ownership/owner_context.dart';
import '../core/ownership/owner_context_notifier.dart';
import '../features/notifications/presentation/expiry_notification_controller.dart';
import '../features/sync/presentation/sync_controller.dart';
import 'router/app_router.dart';
import 'theme/app_theme.dart';
import 'theme/theme_mode_provider.dart';

/// Root widget configuring Material 3 themes, routing, and lifecycle sync triggers.
class SmartRecipeApp extends ConsumerStatefulWidget {
  const SmartRecipeApp({super.key});

  @override
  ConsumerState<SmartRecipeApp> createState() => _SmartRecipeAppState();
}

class _SmartRecipeAppState extends ConsumerState<SmartRecipeApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(syncControllerProvider.notifier).syncNow();
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<OwnerContext?>(ownerContextProvider, (previous, next) {
      if (next != null && next.isSyncEligible && next != previous) {
        Future.microtask(
          () => ref.read(syncControllerProvider.notifier).syncNow(),
        );
      }
    });

    final router = ref.watch(appRouterProvider);
    final themeMode = ref.watch(themeModeProvider);
    ref.watch(expiryNotificationControllerProvider);

    return MaterialApp.router(
      title: 'Sổ Tay Món Ăn',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      routerConfig: router,
    );
  }
}
