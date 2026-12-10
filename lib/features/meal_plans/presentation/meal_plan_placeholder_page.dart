import 'package:flutter/material.dart';

import '../../../core/widgets/feature_placeholder_view.dart';

/// Placeholder shell for the Weekly Meal Plan feature (implemented in F03).
class MealPlanPlaceholderPage extends StatelessWidget {
  const MealPlanPlaceholderPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const FeaturePlaceholderView(
      title: 'Thực đơn tuần',
      icon: Icons.calendar_month_outlined,
      description: 'Xếp món theo ngày/bữa, kiểm tra nguyên liệu từng bữa, xác nhận đã nấu và hoàn tác.',
      plannedPhase: 'F03',
    );
  }
}
