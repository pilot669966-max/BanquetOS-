import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// Фирменный логотип BanquetOS: монограмма с ножом и пинцетом.
/// Единый знак приложения для шапок экранов и карточки «О приложении».
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.size = 64});

  final double size;

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(kRadiusCard),
      child: Image.asset(
        'assets/icon/app_icon.png',
        width: size,
        height: size,
        fit: BoxFit.contain,
        errorBuilder: (context, error, stackTrace) => Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: c.background,
            borderRadius: BorderRadius.circular(kRadiusCard),
            border: Border.all(color: c.cardBorder),
          ),
          child: Icon(
            LucideIcons.lock,
            size: size * 0.44,
            color: c.accent,
          ),
        ),
      ),
    );
  }
}
