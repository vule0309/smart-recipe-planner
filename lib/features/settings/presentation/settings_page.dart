import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/theme_mode_provider.dart';
import '../../../core/config/app_info.dart';
import '../../pantry/presentation/pantry_controller.dart';

/// Settings screen providing Light/Dark theme switching and upcoming module status.
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);
    final warningDays = ref.watch(expiryWarningDaysProvider);
    final theme = Theme.of(context);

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
          const ListTile(
            leading: Icon(Icons.person_outline),
            title: Text('Tài khoản & đồng bộ'),
            subtitle: Text('Chưa tích hợp — triển khai ở F04'),
          ),
          ListTile(
            leading: const Icon(Icons.notifications_outlined),
            title: const Text('Nhắc hạn nguyên liệu'),
            subtitle: Text(
              'Cảnh báo trước $warningDays ngày (thông báo OS ở F06)',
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
          const ListTile(
            leading: Icon(Icons.info_outline),
            title: Text(AppInfo.appName),
            subtitle: Text('Khung nền tảng F00.2 (${AppInfo.packageId})'),
          ),
        ],
      ),
    );
  }
}
