import 'package:flutter/material.dart';

import '../../../core/widgets/feature_placeholder_view.dart';

/// Placeholder shell for the AI Suggestions feature (implemented in F05).
class AiPlaceholderPage extends StatelessWidget {
  const AiPlaceholderPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const FeaturePlaceholderView(
      title: 'AI gợi ý món ăn',
      icon: Icons.auto_awesome_outlined,
      description: 'Gợi ý món từ nguyên liệu sẵn có, khẩu phần và yêu cầu ăn uống qua streaming.',
      plannedPhase: 'F05',
    );
  }
}
