import 'package:flutter/material.dart';

import '../../../core/widgets/feature_placeholder_view.dart';

/// Placeholder shell for the Recipes notebook feature (implemented in F02).
class RecipesPlaceholderPage extends StatelessWidget {
  const RecipesPlaceholderPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const FeaturePlaceholderView(
      title: 'Sổ tay món ăn',
      icon: Icons.menu_book_outlined,
      description: 'Lưu món từ AI hoặc tự thêm thủ công, tìm kiếm và đánh dấu yêu thích.',
      plannedPhase: 'F02',
    );
  }
}
