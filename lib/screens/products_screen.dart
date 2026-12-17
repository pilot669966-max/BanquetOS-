import 'package:material_ui/material_ui.dart';

import 'placeholder_screen.dart';

/// Экран 3: «Продукты» — база сырья (реализация на Этапе 2).
class ProductsScreen extends StatelessWidget {
  const ProductsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const PlaceholderScreen(
      title: 'Продукты',
      icon: Icons.kitchen_outlined,
      stageNote: 'База сырья, брутто/нетто, цены BYN и КБЖУ\nбудут реализованы на Этапе 2.',
    );
  }
}