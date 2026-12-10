import 'package:flutter/material.dart';

import '../../../core/widgets/feature_placeholder_view.dart';

/// Placeholder shell for the Pantry feature (implemented in F01).
class PantryPlaceholderPage extends StatelessWidget {
  const PantryPlaceholderPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const FeaturePlaceholderView(
      title: 'Kho nguyên liệu',
      icon: Icons.kitchen_outlined,
      description:
          'Quản lý nguyên liệu hiện có theo lô, đơn vị chuẩn và hạn sử dụng.',
      plannedPhase: 'F01',
    );
  }
}
