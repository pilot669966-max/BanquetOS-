import 'package:material_ui/material_ui.dart';

import 'placeholder_screen.dart';

/// Экран 4: «Настройки» — калькулятор маржи, синхронизация (реализация на Этапе 2).
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const PlaceholderScreen(
      title: 'Настройки',
      icon: Icons.settings_outlined,
      stageNote: 'Калькулятор маржи и синхронизация\nбудут реализованы на Этапе 2.',
    );
  }
}