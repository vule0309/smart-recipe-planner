import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/theme_mode_provider.dart';
import '../../../core/config/app_info.dart';
import '../../../core/network/network_status_provider.dart';
import '../../../core/ownership/owner_context_notifier.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../auth/presentation/auth_page.dart';
import '../../notifications/domain/expiry_notification_gateway.dart';
import '../../notifications/presentation/expiry_notification_controller.dart';
import '../../pantry/presentation/pantry_controller.dart';
import '../../sync/data/drift_outbox_repository.dart';
import '../../sync/domain/outbox_entry.dart';
import '../../sync/presentation/sync_controller.dart';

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
    final offline = ref.watch(networkStatusProvider).value == false;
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
            title: const Text('Tài khoản'),
            subtitle: Text(
              '$accountSubtitle\n${offline ? 'Đang offline · Dữ liệu được lưu trên thiết bị' : 'Đã kết nối mạng'}${syncStatus.rejectedCount > 0 ? '\nMột số thay đổi chưa lưu được lên tài khoản.' : ''}',
            ),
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
            subtitle: Text('Sổ tay món ăn và lập thực đơn'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmSignOut(BuildContext context, WidgetRef ref) async {
    final entries = await ref.read(outboxRepositoryProvider).listAll();
    final pendingCount = entries
        .where(
          (entry) =>
              entry.status != OutboxStatus.accepted &&
              entry.status != OutboxStatus.resolved,
        )
        .length;
    if (!context.mounted) return;

    final message = pendingCount > 0
        ? 'Bạn còn $pendingCount thay đổi chưa lưu lên tài khoản nên chúng chưa xuất hiện trên thiết bị khác. Dữ liệu vẫn được giữ riêng cho tài khoản này trên thiết bị.'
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
