import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/theme_mode_provider.dart';
import '../../../core/config/app_info.dart';
import '../../../core/network/network_status_provider.dart';
import '../../../core/ownership/owner_context.dart';
import '../../../core/ownership/owner_context_notifier.dart';
import '../../auth/domain/auth_session.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../auth/presentation/auth_page.dart';
import '../../notifications/domain/expiry_notification_gateway.dart';
import '../../notifications/presentation/expiry_notification_controller.dart';
import '../../pantry/presentation/pantry_controller.dart';
import '../../sync/domain/sync_remote_gateway.dart';
import '../../sync/presentation/sync_controller.dart';

/// Settings screen organized into user-friendly Material 3 sections:
/// Account, Backup & Sync, Expiry Notifications, Appearance, and App Info.
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  static const List<int> _warningDayOptions = [1, 2, 3, 5, 7];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);
    final warningDays = ref.watch(expiryWarningDaysProvider);
    final owner = ref.watch(ownerContextProvider);
    final session = ref.watch(authSessionProvider).value;
    final syncStatus = ref.watch(syncControllerProvider);
    final offline = ref.watch(networkStatusProvider).value == false;
    final notifState = ref.watch(expiryNotificationControllerProvider);
    final notificationsEnabled = ref.watch(expiryNotificationsEnabledProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Thiết lập')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          _AccountCard(
            session: session,
            owner: owner,
            onSignOut: () => _confirmSignOut(context, ref),
            onSignIn: () {
              Navigator.of(
                context,
              ).push(MaterialPageRoute<void>(builder: (_) => const AuthPage()));
            },
          ),
          const SizedBox(height: 16),
          const _SectionHeader(title: 'Giao diện'),
          const SizedBox(height: 8),
          _AppearanceCard(
            themeMode: themeMode,
            onChanged: (mode) {
              ref.read(themeModeProvider.notifier).setThemeMode(mode);
            },
          ),
          const SizedBox(height: 16),
          const _SectionHeader(title: 'Sao lưu & Đồng bộ'),
          const SizedBox(height: 8),
          _SyncCard(
            offline: offline,
            owner: owner,
            syncStatus: syncStatus,
            onSyncNow: () => _handleSyncNow(context, ref, offline),
          ),
          const SizedBox(height: 16),
          const _SectionHeader(title: 'Thông báo & Kho'),
          const SizedBox(height: 8),
          _ExpiryNotificationCard(
            warningDays: warningDays,
            notifState: notifState,
            notificationsEnabled: notificationsEnabled,
            onToggleNotifications: (enabled) =>
                _toggleNotifications(context, ref, enabled),
            onSelectDays: (days) {
              ref.read(expiryWarningDaysProvider.notifier).setDays(days);
            },
          ),
          const SizedBox(height: 16),
          const _SectionHeader(title: 'Thông tin & Hỗ trợ'),
          const SizedBox(height: 8),
          _AboutCard(onShowQuickGuide: () => _showQuickGuideSheet(context)),
        ],
      ),
    );
  }

  Future<void> _handleSyncNow(
    BuildContext context,
    WidgetRef ref,
    bool offline,
  ) async {
    if (offline) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Đang offline. Thay đổi sẽ tự đồng bộ khi có kết nối mạng.',
          ),
        ),
      );
      return;
    }
    final result = await ref.read(syncControllerProvider.notifier).syncNow();
    if (!context.mounted) return;
    final message = switch (result.runState) {
      SyncRunState.idle => 'Đã đồng bộ dữ liệu với tài khoản.',
      SyncRunState.needsAttention =>
        'Đã đồng bộ. Có món cần kiểm tra lại trong Thực đơn.',
      SyncRunState.error =>
        'Chưa đồng bộ được lúc này. Dữ liệu vẫn an toàn trên thiết bị.',
      SyncRunState.syncing => 'Đang đồng bộ...',
    };
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _toggleNotifications(
    BuildContext context,
    WidgetRef ref,
    bool enabled,
  ) async {
    final status = await ref
        .read(expiryNotificationControllerProvider.notifier)
        .setPhoneNotificationsEnabled(enabled);
    if (!context.mounted) return;
    final message = enabled
        ? (status == NotificationPermissionStatus.granted
              ? 'Đã bật thông báo nhắc hạn ra điện thoại.'
              : 'Chưa được cấp quyền thông báo. Cảnh báo vẫn hiển thị trong Kho.')
        : 'Đã tắt thông báo điện thoại. Cảnh báo vẫn hiển thị trong Kho.';
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _confirmSignOut(BuildContext context, WidgetRef ref) async {
    final pendingCount = await ref
        .read(syncControllerProvider.notifier)
        .countUnsyncedChanges();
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

  void _showQuickGuideSheet(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    const steps = [
      (
        icon: Icons.kitchen_outlined,
        title: '1. Quản lý kho nguyên liệu',
        desc: 'Thêm nguyên liệu đang có theo số lượng, đơn vị và hạn sử dụng để theo dõi tồn kho và nhận nhắc hạn.',
      ),
      (
        icon: Icons.auto_awesome_outlined,
        title: '2. Nhờ AI gợi ý món ăn',
        desc: 'Chọn nguyên liệu sẵn có, số người ăn, thời gian nấu và lưu ngay món ưng ý vào sổ tay.',
      ),
      (
        icon: Icons.menu_book_outlined,
        title: '3. Lưu giữ sổ tay món ăn',
        desc: 'Tự thêm công thức cá nhân, chỉnh sửa định lượng, tìm kiếm nhanh và đánh dấu món yêu thích.',
      ),
      (
        icon: Icons.calendar_month_outlined,
        title: '4. Lên thực đơn & trừ kho',
        desc: 'Xếp món vào từng ngày, kiểm tra nguyên liệu đủ/thiếu của bữa ăn và xác nhận đã nấu để tự động trừ kho.',
      ),
    ];

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Hướng dẫn sử dụng nhanh',
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 4),
              Text(
                'Quy trình 4 bước để nấu ăn gọn gàng hơn mỗi ngày',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              for (final step in steps) ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CircleAvatar(
                      radius: 18,
                      backgroundColor: colors.secondaryContainer,
                      foregroundColor: colors.onSecondaryContainer,
                      child: Icon(step.icon, size: 18),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(step.title, style: theme.textTheme.titleSmall),
                          const SizedBox(height: 2),
                          Text(
                            step.desc,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(
        title,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.primary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

class _AccountCard extends StatelessWidget {
  const _AccountCard({
    required this.session,
    required this.owner,
    required this.onSignOut,
    required this.onSignIn,
  });

  final AuthSession? session;
  final OwnerContext? owner;
  final VoidCallback onSignOut;
  final VoidCallback onSignIn;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDevFixture = session == null && owner?.isDevFixture == true;

    final String title;
    final String subtitle;
    final String avatarText;
    if (session != null) {
      final email = session!.email;
      final localPart = email.split('@').first;
      title = localPart.isNotEmpty ? localPart : 'Tài khoản';
      subtitle = 'Đã đăng nhập: $email';
      avatarText = email.isNotEmpty ? email[0].toUpperCase() : 'U';
    } else if (isDevFixture) {
      title = 'Chế độ phát triển';
      subtitle = 'Chế độ fixture phát triển (chỉ lưu local)';
      avatarText = 'D';
    } else {
      title = 'Tài khoản';
      subtitle = 'Chưa có phiên đăng nhập';
      avatarText = '?';
    }

    return _SettingsCard(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 24,
                  backgroundColor: colors.primaryContainer,
                  foregroundColor: colors.onPrimaryContainer,
                  child: Text(
                    avatarText,
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: colors.onPrimaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (session != null) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: onSignOut,
                icon: const Icon(Icons.logout, size: 18),
                label: const Text('Đăng xuất'),
              ),
            ] else if (!isDevFixture) ...[
              const SizedBox(height: 12),
              FilledButton.tonal(
                onPressed: onSignIn,
                child: const Text('Đăng nhập'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SyncCard extends StatelessWidget {
  const _SyncCard({
    required this.offline,
    required this.owner,
    required this.syncStatus,
    required this.onSyncNow,
  });

  final bool offline;
  final OwnerContext? owner;
  final SyncStatusSnapshot syncStatus;
  final VoidCallback onSyncNow;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final canSync = owner?.isSyncEligible == true;
    final isSyncing = syncStatus.runState == SyncRunState.syncing;

    final networkText = offline
        ? 'Đang offline · Dữ liệu được lưu trên thiết bị'
        : 'Đã kết nối mạng';
    final lastSyncedText = _formatLastSynced(syncStatus.lastSyncedAtUtc);

    return _SettingsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            leading: Icon(
              offline ? Icons.cloud_off_outlined : Icons.cloud_done_outlined,
              color: offline ? colors.onSurfaceVariant : colors.primary,
            ),
            title: Text(offline ? 'Ngoại tuyến' : 'Trực tuyến'),
            subtitle: Text(networkText),
          ),
          if (canSync) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Đồng bộ gần nhất',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(lastSyncedText, style: theme.textTheme.bodyMedium),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton.tonalIcon(
                    onPressed: (offline || isSyncing) ? null : onSyncNow,
                    icon: isSyncing
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.sync, size: 18),
                    label: Text(isSyncing ? 'Đang đồng bộ' : 'Đồng bộ ngay'),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  static String _formatLastSynced(DateTime? lastSyncedAtUtc) {
    if (lastSyncedAtUtc == null) {
      return 'Tự động đồng bộ khi có mạng';
    }
    final local = lastSyncedAtUtc.toLocal();
    final diff = DateTime.now().difference(local);
    if (diff.inSeconds < 60) {
      return 'Vừa xong';
    }
    if (diff.inMinutes < 60) {
      return '${diff.inMinutes} phút trước';
    }
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final dd = local.day.toString().padLeft(2, '0');
    final mo = local.month.toString().padLeft(2, '0');
    return '$hh:$mm · $dd/$mo/${local.year}';
  }
}

class _ExpiryNotificationCard extends StatelessWidget {
  const _ExpiryNotificationCard({
    required this.warningDays,
    required this.notifState,
    required this.notificationsEnabled,
    required this.onToggleNotifications,
    required this.onSelectDays,
  });

  final int warningDays;
  final ExpiryNotificationState notifState;
  final bool notificationsEnabled;
  final ValueChanged<bool> onToggleNotifications;
  final ValueChanged<int> onSelectDays;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final supportsPhoneNotifications =
        notifState.permissionStatus != NotificationPermissionStatus.unsupported;
    final switchValue =
        notificationsEnabled &&
        notifState.permissionStatus == NotificationPermissionStatus.granted;

    final String statusText;
    if (!supportsPhoneNotifications) {
      statusText = 'Cảnh báo trong ứng dụng (${notifState.scheduledCount} lô)';
    } else if (notifState.permissionStatus ==
        NotificationPermissionStatus.denied) {
      statusText = 'Chưa cấp quyền thông báo (chỉ hiển thị trong kho)';
    } else if (!notificationsEnabled) {
      statusText = 'Đã tắt thông báo điện thoại (chỉ hiển thị trong kho)';
    } else {
      statusText = 'Đã bật (${notifState.scheduledCount} lịch nhắc)';
    }

    return _SettingsCard(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  switchValue || !supportsPhoneNotifications
                      ? Icons.notifications_outlined
                      : Icons.notifications_off_outlined,
                  color: switchValue ? colors.primary : colors.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Nhắc hạn nguyên liệu',
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        statusText,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (supportsPhoneNotifications) ...[
                  const SizedBox(width: 8),
                  Switch(
                    value: switchValue,
                    onChanged: notifState.isCheckingPermission
                        ? null
                        : onToggleNotifications,
                  ),
                ],
              ],
            ),
            const SizedBox(height: 14),
            Text('Báo trước khi hết hạn', style: theme.textTheme.labelLarge),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: SettingsPage._warningDayOptions
                  .map(
                    (days) => ChoiceChip(
                      label: Text('$days ngày'),
                      selected: warningDays == days,
                      onSelected: (selected) {
                        if (selected) onSelectDays(days);
                      },
                    ),
                  )
                  .toList(growable: false),
            ),
          ],
        ),
      ),
    );
  }
}

class _AppearanceCard extends StatelessWidget {
  const _AppearanceCard({required this.themeMode, required this.onChanged});

  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onChanged;

  @override
  Widget build(BuildContext context) {
    return _SettingsCard(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: SegmentedButton<ThemeMode>(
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
          onSelectionChanged: (selection) => onChanged(selection.first),
        ),
      ),
    );
  }
}

class _AboutCard extends StatelessWidget {
  const _AboutCard({required this.onShowQuickGuide});

  final VoidCallback onShowQuickGuide;

  @override
  Widget build(BuildContext context) {
    return _SettingsCard(
      child: Column(
        children: [
          ListTile(
            leading: const Icon(Icons.help_outline),
            title: const Text('Hướng dẫn sử dụng nhanh'),
            subtitle: const Text(
              'Tóm tắt 4 bước từ kho nguyên liệu đến thực đơn',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: onShowQuickGuide,
          ),
          const Divider(height: 1),
          const ListTile(
            leading: Icon(Icons.info_outline),
            title: Text(AppInfo.appName),
            subtitle: Text(
              'Phiên bản ${AppInfo.appVersion} · Sổ tay món ăn và lập thực đơn',
            ),
          ),
        ],
      ),
    );
  }
}
