import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/theme_mode_provider.dart';
import '../../../core/config/app_info.dart';
import '../../../core/ownership/owner_context_notifier.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../auth/presentation/auth_page.dart';
import '../../notifications/domain/expiry_notification_gateway.dart';
import '../../notifications/presentation/expiry_notification_controller.dart';
import '../../pantry/presentation/pantry_controller.dart';
import '../../sync/data/drift_outbox_repository.dart';
import '../../sync/data/drift_sync_reconciliation_repository.dart';
import '../../sync/domain/sync_remote_gateway.dart';
import '../../sync/presentation/sync_controller.dart';
import '../../sync/presentation/sync_resolution_sheet.dart';

/// Settings screen providing Light/Dark theme switching, expiry warning
/// configuration, and account session status/actions.
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);
    final warningDays = ref.watch(expiryWarningDaysProvider);
    final owner = ref.watch(ownerContextProvider);
    final session = ref.watch(authSessionProvider).value;
    final syncStatus = ref.watch(syncControllerProvider);
    final notifState = ref.watch(expiryNotificationControllerProvider);
    final theme = Theme.of(context);

    final String accountSubtitle;
    if (session != null) {
      accountSubtitle = 'Đã đăng nhập: ${session.email}';
    } else if (owner?.isDevFixture == true) {
      accountSubtitle = 'Chế độ fixture phát triển (chỉ lưu local)';
    } else {
      accountSubtitle = 'Chưa đăng nhập';
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Thiết lập')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Giao diện', style: theme.textTheme.titleMedium),
          const SizedBox(height: 12),
          SegmentedButton<ThemeMode>(
            segments: const [
              ButtonSegment<ThemeMode>(
                value: ThemeMode.system,
                icon: Icon(Icons.brightness_auto_outlined),
                label: Text('Hệ thống'),
              ),
              ButtonSegment<ThemeMode>(
                value: ThemeMode.light,
                icon: Icon(Icons.light_mode_outlined),
                label: Text('Sáng'),
              ),
              ButtonSegment<ThemeMode>(
                value: ThemeMode.dark,
                icon: Icon(Icons.dark_mode_outlined),
                label: Text('Tối'),
              ),
            ],
            selected: {themeMode},
            onSelectionChanged: (selection) {
              ref
                  .read(themeModeProvider.notifier)
                  .setThemeMode(selection.first);
            },
          ),
          const SizedBox(height: 24),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.person_outline),
            title: const Text('Tài khoản & đồng bộ'),
            subtitle: Text(accountSubtitle),
            trailing: session != null
                ? TextButton(
                    onPressed: () => _confirmSignOut(context, ref),
                    child: const Text('Đăng xuất'),
                  )
                : TextButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const AuthPage(),
                        ),
                      );
                    },
                    child: const Text('Đăng nhập'),
                  ),
          ),
          if (owner != null && owner.isSyncEligible)
            ListTile(
              leading: Icon(
                syncStatus.runState == SyncRunState.syncing
                    ? Icons.sync
                    : (syncStatus.runState == SyncRunState.error ||
                              syncStatus.runState == SyncRunState.needsAttention
                          ? Icons.sync_problem_outlined
                          : Icons.cloud_done_outlined),
              ),
              title: const Text('Trạng thái đồng bộ'),
              subtitle: Text(_formatSyncSubtitle(syncStatus)),
              trailing: TextButton(
                onPressed: syncStatus.runState == SyncRunState.syncing
                    ? null
                    : () => ref.read(syncControllerProvider.notifier).syncNow(),
                child: const Text('Đồng bộ ngay'),
              ),
            ),
          if (syncStatus.rejectedCount > 0)
            ListTile(
              leading: Icon(
                Icons.warning_amber_rounded,
                color: theme.colorScheme.error,
              ),
              title: Text('Xung đột đồng bộ (${syncStatus.rejectedCount})'),
              subtitle: const Text(
                'Nhấn để xem lý do và chọn hủy hoặc điều chỉnh gửi lại',
              ),
              trailing: FilledButton.tonal(
                onPressed: () => _openConflictsList(context, ref),
                child: const Text('Xử lý'),
              ),
            ),
          ListTile(
            leading: const Icon(Icons.notifications_outlined),
            title: const Text('Nhắc hạn nguyên liệu'),
            subtitle: Text(
              _formatNotificationSubtitle(warningDays, notifState),
            ),
            trailing: DropdownButton<int>(
              value: warningDays,
              items: const [1, 2, 3, 5, 7]
                  .map(
                    (days) => DropdownMenuItem<int>(
                      value: days,
                      child: Text('$days ngày'),
                    ),
                  )
                  .toList(growable: false),
              onChanged: (days) {
                if (days != null) {
                  ref.read(expiryWarningDaysProvider.notifier).setDays(days);
                }
              },
            ),
          ),
          if (notifState.permissionStatus ==
              NotificationPermissionStatus.denied)
            Padding(
              padding: const EdgeInsets.only(left: 56, right: 16, bottom: 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: notifState.isCheckingPermission
                      ? null
                      : () async {
                          final status = await ref
                              .read(
                                expiryNotificationControllerProvider.notifier,
                              )
                              .requestPermission();
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                status == NotificationPermissionStatus.granted
                                    ? 'Đã bật thông báo nhắc hạn nguyên liệu.'
                                    : 'Chưa được cấp quyền thông báo. Quản lý kho vẫn hoạt động bình thường.',
                              ),
                            ),
                          );
                        },
                  icon: const Icon(Icons.notifications_active_outlined),
                  label: const Text('Cấp quyền thông báo'),
                ),
              ),
            ),
          const ListTile(
            leading: Icon(Icons.info_outline),
            title: Text(AppInfo.appName),
            subtitle: Text('Nền tảng ${AppInfo.packageId}'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmSignOut(BuildContext context, WidgetRef ref) async {
    final pendingCount =
        (await ref.read(outboxRepositoryProvider).listPending()).length;
    if (!context.mounted) return;

    final message = pendingCount > 0
        ? 'Bạn còn $pendingCount thay đổi chưa đồng bộ. Dữ liệu này vẫn được giữ riêng an toàn cho tài khoản hiện tại trên máy.'
        : 'Bạn sẽ cần đăng nhập lại (khi có mạng) để truy cập dữ liệu tài khoản này.';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Đăng xuất tài khoản?'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Đăng xuất'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    final result = await ref.read(authControllerProvider).signOut();
    if (!context.mounted) return;
    result.when(
      success: (_) {},
      failure: (err) =>
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(err.message))),
    );
  }

  String _formatSyncSubtitle(SyncStatusSnapshot status) {
    if (status.runState == SyncRunState.syncing) {
      return 'Đang đồng bộ...';
    }
    if (status.rejectedCount > 0) {
      return 'Cần xử lý ${status.rejectedCount} xung đột đồng bộ';
    }
    if (status.totalUnsynced > 0) {
      final err = status.lastErrorMessage;
      return err == null
          ? 'Còn ${status.totalUnsynced} thay đổi chờ đồng bộ'
          : 'Còn ${status.totalUnsynced} thay đổi chờ đồng bộ · $err';
    }
    if (status.lastSyncedAtUtc != null) {
      return 'Đã đồng bộ tất cả thay đổi';
    }
    return 'Sẵn sàng đồng bộ khi có mạng';
  }

  Future<void> _openConflictsList(BuildContext context, WidgetRef ref) async {
    final conflicts = await ref
        .read(syncReconciliationRepositoryProvider)
        .listConflicts();
    if (!context.mounted) return;
    if (conflicts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Không còn xung đột nào cần xử lý.')),
      );
      return;
    }
    if (conflicts.length == 1) {
      await SyncResolutionSheet.show(context, conflicts.first);
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (sheetContext) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Danh sách xung đột cần xử lý',
            style: Theme.of(sheetContext).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          for (final item in conflicts)
            ListTile(
              leading: const Icon(Icons.sync_problem_outlined),
              title: Text(item.dishName),
              subtitle: Text(item.reasonMessage),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Navigator.of(sheetContext).pop();
                SyncResolutionSheet.show(context, item);
              },
            ),
        ],
      ),
    );
  }

  static String _formatNotificationSubtitle(
    int warningDays,
    ExpiryNotificationState notifState,
  ) {
    final statusText = switch (notifState.permissionStatus) {
      NotificationPermissionStatus.granted =>
        'Đã bật (${notifState.scheduledCount} lịch nhắc)',
      NotificationPermissionStatus.denied =>
        'Chưa cấp quyền thông báo (chỉ hiển thị trong kho)',
      NotificationPermissionStatus.unsupported =>
        'Cảnh báo trong ứng dụng (${notifState.scheduledCount} lô)',
    };
    return 'Cảnh báo trước $warningDays ngày · $statusText';
  }
}
