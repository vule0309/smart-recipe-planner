import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/network_status_provider.dart';
import '../../core/ownership/owner_context_notifier.dart';
import '../../features/sync/presentation/sync_controller.dart';
import '../../features/sync/domain/outbox_entry.dart';

/// Keeps routine sync status in Settings and surfaces actionable issues elsewhere.
class AppShellScaffold extends ConsumerWidget {
  const AppShellScaffold({required this.navigationShell, super.key});
  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final owner = ref.watch(ownerContextProvider);
    final hasCookingConflict =
        ref
            .watch(outboxEntriesStreamProvider)
            .value
            ?.any(
              (entry) =>
                  entry.aggregateType == 'cooking_event' &&
                  entry.status == OutboxStatus.rejected,
            ) ==
        true;
    final offline = ref.watch(networkStatusProvider).value == false;
    final showStatus =
        owner?.isSyncEligible == true &&
        navigationShell.currentIndex != 4 &&
        (offline || (hasCookingConflict && navigationShell.currentIndex != 3));
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      body: Column(
        children: [
          Expanded(child: navigationShell),
          if (showStatus)
            Material(
              key: const ValueKey('shell_sync_banner'),
              color: offline
                  ? colors.surfaceContainerHighest
                  : colors.tertiaryContainer,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    Icon(
                      offline ? Icons.cloud_off_outlined : Icons.info_outline,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        offline
                            ? 'Đang offline · Thay đổi được lưu trên thiết bị'
                            : 'Có món cần kiểm tra nguyên liệu trong thực đơn',
                      ),
                    ),
                    if (!offline)
                      TextButton(
                        onPressed: () => navigationShell.goBranch(3),
                        child: const Text('Xem'),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: navigationShell.currentIndex,
        onDestinationSelected: (index) => navigationShell.goBranch(
          index,
          initialLocation: index == navigationShell.currentIndex,
        ),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.kitchen_outlined),
            selectedIcon: Icon(Icons.kitchen),
            label: 'Kho',
          ),
          NavigationDestination(
            icon: Icon(Icons.auto_awesome_outlined),
            selectedIcon: Icon(Icons.auto_awesome),
            label: 'AI',
          ),
          NavigationDestination(
            icon: Icon(Icons.menu_book_outlined),
            selectedIcon: Icon(Icons.menu_book),
            label: 'Sổ tay',
          ),
          NavigationDestination(
            icon: Icon(Icons.calendar_month_outlined),
            selectedIcon: Icon(Icons.calendar_month),
            label: 'Thực đơn',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings),
            label: 'Thiết lập',
          ),
        ],
      ),
    );
  }
}
