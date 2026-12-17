import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'placeholder_screen.dart';

/// Экран 1: «Заказы» — список банкетов (реализация на Этапе 4).
class OrdersScreen extends StatelessWidget {
  const OrdersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const PlaceholderScreen(
      title: 'Заказы',
      icon: LucideIcons.receipt,
      stageNote: 'Список банкетов, смета и список закупки\nбудут реализованы на Этапе 4.',
    );
  }
}