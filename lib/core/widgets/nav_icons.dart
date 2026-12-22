import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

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

  static const Color activeColor = Color(0xFF118A5D);
  static const Color inactiveColor = Color(0xFF5C6B64);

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
