import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// Неконтрастный фон с итальянским контурным паттерном.
/// Паттерн мягко просвечивает под карточками и не мешает читать текст.
class BanquetPatternBackground extends StatelessWidget {
  const BanquetPatternBackground({super.key, required this.child});

  final Widget child;

  /// Светлое значение оставлено для совместимости; в UI используется тема.
  static const Color baseColor = Color(0xFFF4F7F5);

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Stack(
      children: [
        Positioned.fill(
          child: ColoredBox(color: c.background),
        ),
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              image: DecorationImage(
                image: const AssetImage('assets/images/italian_pattern.png'),
                repeat: ImageRepeat.repeat,
                scale: 2.2,
                opacity: isDark ? 0.10 : 0.48,
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}
