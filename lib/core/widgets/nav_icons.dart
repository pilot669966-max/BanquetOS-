import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';

enum BanquetTabIconType { orders, recipes, products, settings }

/// Обёртка над иконками Lucide для нижней панели навигации.
class BanquetNavIcon extends StatelessWidget {
  const BanquetNavIcon({
    super.key,
    required this.type,
    required this.isActive,
    this.size = 24.0,
  });

  final BanquetTabIconType type;
  final bool isActive;
  final double size;

  // Цвета навигации берутся из семантических токенов темы.
  static const Color activeColor = AppColors.accent;
  static const Color inactiveColor = AppColors.textSecondary;

  IconData get _icon => switch (type) {
        BanquetTabIconType.orders => LucideIcons.clipboardList,
        BanquetTabIconType.recipes => LucideIcons.bookOpen,
        BanquetTabIconType.products => LucideIcons.shoppingBasket,
        BanquetTabIconType.settings => LucideIcons.slidersHorizontal,
      };

  @override
  Widget build(BuildContext context) {
    return Icon(
      _icon,
      size: size,
      color: isActive ? activeColor : inactiveColor,
    );
  }
}
