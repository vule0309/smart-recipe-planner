import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/network_status_provider.dart';
import '../../core/ownership/owner_context_notifier.dart';
import '../../features/sync/domain/outbox_entry.dart';
import '../../features/sync/presentation/sync_controller.dart';

/// Keeps routine sync status in Settings and surfaces actionable issues elsewhere.
class AppShellScaffold extends ConsumerStatefulWidget {
  const AppShellScaffold({required this.navigationShell, super.key});
  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<AppShellScaffold> createState() => _AppShellScaffoldState();
}

class _AppShellScaffoldState extends ConsumerState<AppShellScaffold> {
  static const Duration _reconnectedBannerDuration = Duration(seconds: 3);

  Timer? _reconnectedTimer;
  bool _wasOffline = false;
  bool _showReconnectedBanner = false;

  @override
  void initState() {
    super.initState();
    _wasOffline = ref.read(networkStatusProvider).value == false;
  }

  @override
  void dispose() {
    _reconnectedTimer?.cancel();
    super.dispose();
  }

  void _triggerReconnectedBanner() {
    _reconnectedTimer?.cancel();
    setState(() => _showReconnectedBanner = true);
    _reconnectedTimer = Timer(_reconnectedBannerDuration, () {
      if (!mounted) return;
      setState(() => _showReconnectedBanner = false);
    });
  }

  void _clearReconnectedBanner() {
    _reconnectedTimer?.cancel();
    if (_showReconnectedBanner) {
      setState(() => _showReconnectedBanner = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<bool>>(networkStatusProvider, (_, next) {
      final isOnline = next.value;
      if (isOnline == false) {
        _wasOffline = true;
        _clearReconnectedBanner();
      } else if (isOnline == true && _wasOffline) {
        _wasOffline = false;
        _triggerReconnectedBanner();
      }
    });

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
    final notInSettings = widget.navigationShell.currentIndex != 4;
    final showStatus =
        owner?.isSyncEligible == true &&
        notInSettings &&
        (offline ||
            (hasCookingConflict && widget.navigationShell.currentIndex != 3));
    final showReconnected =
        !offline && !showStatus && _showReconnectedBanner && notInSettings;
    final colors = Theme.of(context).colorScheme;

    return Scaffold(
      body: Column(
        children: [
          Expanded(child: widget.navigationShell),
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
                        onPressed: () => widget.navigationShell.goBranch(3),
                        child: const Text('Xem'),
                      ),
                  ],
                ),
              ),
            )
          else if (showReconnected)
            Material(
              key: const ValueKey('shell_reconnected_banner'),
              color: colors.primaryContainer,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.cloud_done_outlined,
                      size: 20,
                      color: colors.onPrimaryContainer,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Đã kết nối mạng trở lại',
                        style: TextStyle(color: colors.onPrimaryContainer),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: widget.navigationShell.currentIndex,
        onDestinationSelected: (index) => widget.navigationShell.goBranch(
          index,
          initialLocation: index == widget.navigationShell.currentIndex,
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
