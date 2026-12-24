import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// Неконтрастный фон с итальянским контурным паттерном.
/// Паттерн мягко просвечивает под карточками и не мешает читать текст.
class BanquetPatternBackground extends StatelessWidget {
  const BanquetPatternBackground({super.key, required this.child});

  final Widget child;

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
          child: _patternLayer(isDark: isDark),
        ),
        child,
      ],
    );
  }

  Widget _patternLayer({required bool isDark}) {
    final layer = DecoratedBox(
      decoration: BoxDecoration(
        image: DecorationImage(
          image: const AssetImage('assets/images/italian_pattern.png'),
          repeat: ImageRepeat.repeat,
          scale: 2.2,
          opacity: isDark ? 0.32 : 0.48,
        ),
      ),
    );
    if (!isDark) return layer;
    // На тёмном фоне исходные светло-серые контуры не видны — инвертируем
    // картинку с усилением контраста, чтобы фон стал тёмным, а линии светлыми.
    return ColorFiltered(
      colorFilter: const ColorFilter.matrix(<double>[
        -4, 0, 0, 0, 1020,
        0, -4, 0, 0, 1020,
        0, 0, -4, 0, 1020,
        0, 0, 0, 1, 0,
      ]),
      child: layer,
    );
  }
}
