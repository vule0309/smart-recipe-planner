import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/ownership/owner_context.dart';
import '../core/network/network_status_provider.dart';
import '../core/ownership/owner_context_notifier.dart';
import '../features/notifications/presentation/expiry_notification_controller.dart';
import '../features/sync/presentation/sync_controller.dart';
import '../features/sync/domain/outbox_entry.dart';
import '../features/sync/domain/sync_remote_gateway.dart';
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
  Timer? _syncTimer;

  void _scheduleSync() {
    _syncTimer?.cancel();
    _syncTimer = Timer(const Duration(seconds: 1), () {
      if (mounted && ref.read(networkStatusProvider).value == true) {
        if (ref.read(syncControllerProvider).runState == SyncRunState.syncing) {
          _scheduleSync();
          return;
        }
        ref.read(syncControllerProvider.notifier).syncNow();
      }
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.invalidate(networkStatusProvider);
      ref.read(syncControllerProvider.notifier).syncNow();
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(networkStatusProvider, (previous, next) {
      final sync = ref.read(syncControllerProvider);
      if (next.value == true &&
          (previous?.value != true ||
              sync.totalUnsynced > 0 ||
              sync.runState == SyncRunState.error)) {
        _scheduleSync();
      }
    });
    ref.listen(outboxEntriesStreamProvider, (previous, next) {
      final knownIds =
          previous?.value?.map((entry) => entry.operationId).toSet() ??
          <String>{};
      if (next.value?.any(
            (entry) =>
                entry.status == OutboxStatus.pending &&
                !knownIds.contains(entry.operationId),
          ) ==
          true) {
        _scheduleSync();
      }
    });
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
