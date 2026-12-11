import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ownership/owner_context_notifier.dart';
import '../../features/sync/domain/sync_remote_gateway.dart';
import '../../features/sync/presentation/sync_controller.dart';

/// Top-level navigation shell with a Material 3 bottom [NavigationBar]
/// and a compact live sync status bar when an authenticated user has
/// active sync progress, pending operations, or conflicts.
class AppShellScaffold extends ConsumerWidget {
  const AppShellScaffold({required this.navigationShell, super.key});

  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final owner = ref.watch(ownerContextProvider);
    final syncStatus = ref.watch(syncControllerProvider);
    final showSyncDetails = owner != null && owner.isSyncEligible;
    final issueCount = syncStatus.rejectedCount + syncStatus.unknownResultCount;
    final badgeCount = issueCount > 0 ? issueCount : syncStatus.pendingCount;

    return Scaffold(
      body: Column(
        children: [
          Expanded(child: navigationShell),
          if (showSyncDetails)
            _ShellSyncStatusBanner(
              syncStatus: syncStatus,
              onSyncNow: () =>
                  ref.read(syncControllerProvider.notifier).syncNow(),
              onOpenSettings: () => navigationShell.goBranch(4),
            ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: navigationShell.currentIndex,
        onDestinationSelected: (index) {
          navigationShell.goBranch(
            index,
            initialLocation: index == navigationShell.currentIndex,
          );
        },
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.kitchen_outlined),
            selectedIcon: Icon(Icons.kitchen),
            label: 'Kho',
          ),
          const NavigationDestination(
            icon: Icon(Icons.auto_awesome_outlined),
            selectedIcon: Icon(Icons.auto_awesome),
            label: 'AI',
          ),
          const NavigationDestination(
            icon: Icon(Icons.menu_book_outlined),
            selectedIcon: Icon(Icons.menu_book),
            label: 'Sổ tay',
          ),
          const NavigationDestination(
            icon: Icon(Icons.calendar_month_outlined),
            selectedIcon: Icon(Icons.calendar_month),
            label: 'Thực đơn',
          ),
          NavigationDestination(
            icon: _SettingsNavIcon(
              selected: false,
              showBadge: showSyncDetails && badgeCount > 0,
              count: badgeCount,
              isError: syncStatus.rejectedCount > 0,
            ),
            selectedIcon: _SettingsNavIcon(
              selected: true,
              showBadge: showSyncDetails && badgeCount > 0,
              count: badgeCount,
              isError: syncStatus.rejectedCount > 0,
            ),
            label: 'Thiết lập',
          ),
        ],
      ),
    );
  }
}

class _SettingsNavIcon extends StatelessWidget {
  const _SettingsNavIcon({
    required this.selected,
    required this.showBadge,
    required this.count,
    required this.isError,
  });

  final bool selected;
  final bool showBadge;
  final int count;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final icon = Icon(selected ? Icons.settings : Icons.settings_outlined);
    if (!showBadge) return icon;

    final colorScheme = Theme.of(context).colorScheme;
    return Badge(
      backgroundColor: isError ? colorScheme.error : colorScheme.primary,
      textColor: isError ? colorScheme.onError : colorScheme.onPrimary,
      label: Text('$count'),
      child: icon,
    );
  }
}

class _ShellSyncStatusBanner extends StatelessWidget {
  const _ShellSyncStatusBanner({
    required this.syncStatus,
    required this.onSyncNow,
    required this.onOpenSettings,
  });

  final SyncStatusSnapshot syncStatus;
  final VoidCallback onSyncNow;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    if (syncStatus.rejectedCount > 0) {
      return Material(
        key: const ValueKey('shell_sync_banner'),
        color: colorScheme.errorContainer,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Row(
            children: [
              Icon(
                Icons.warning_amber_rounded,
                size: 18,
                color: colorScheme.onErrorContainer,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${syncStatus.rejectedCount} xung đột đồng bộ cần xử lý',
                  style: TextStyle(color: colorScheme.onErrorContainer),
                ),
              ),
              TextButton(onPressed: onOpenSettings, child: const Text('Xử lý')),
            ],
          ),
        ),
      );
    }

    if (syncStatus.runState == SyncRunState.syncing) {
      return Material(
        key: const ValueKey('shell_sync_banner'),
        color: colorScheme.surfaceContainerHighest,
        child: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LinearProgressIndicator(minHeight: 2),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Row(
                children: [
                  Icon(Icons.sync, size: 16),
                  SizedBox(width: 8),
                  Expanded(child: Text('Đang đồng bộ dữ liệu...')),
                ],
              ),
            ),
          ],
        ),
      );
    }

    if (syncStatus.unknownResultCount > 0) {
      return Material(
        key: const ValueKey('shell_sync_banner'),
        color: colorScheme.tertiaryContainer,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Row(
            children: [
              Icon(
                Icons.cloud_off_outlined,
                size: 18,
                color: colorScheme.onTertiaryContainer,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${syncStatus.unknownResultCount} thay đổi chưa rõ kết quả đồng bộ',
                  style: TextStyle(color: colorScheme.onTertiaryContainer),
                ),
              ),
              TextButton(onPressed: onSyncNow, child: const Text('Thử lại')),
            ],
          ),
        ),
      );
    }

    if (syncStatus.pendingCount > 0) {
      return Material(
        key: const ValueKey('shell_sync_banner'),
        color: colorScheme.surfaceContainerHighest,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Row(
            children: [
              Icon(
                Icons.cloud_upload_outlined,
                size: 18,
                color: colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Còn ${syncStatus.pendingCount} thay đổi chờ đồng bộ',
                  style: TextStyle(color: colorScheme.onSurfaceVariant),
                ),
              ),
              TextButton(onPressed: onSyncNow, child: const Text('Đồng bộ')),
            ],
          ),
        ),
      );
    }

    return const SizedBox.shrink();
  }
}
