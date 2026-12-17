import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'placeholder_screen.dart';

/// Экран 2: «Кулинарная книга» — рецепты / ТТК (реализация на Этапе 3).
class CookbookScreen extends StatelessWidget {
  const CookbookScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const PlaceholderScreen(
      title: 'Кулинарная книга',
      icon: LucideIcons.bookOpen,
      stageNote: 'Рецепты и карточки ТТК с авторасчетом\nбудут реализованы на Этапе 3.',
    );
  }
}