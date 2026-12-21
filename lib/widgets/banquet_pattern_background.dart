import 'package:material_ui/material_ui.dart';

/// Неконтрастный фон с итальянским контурным паттерном.
/// Паттерн мягко просвечивает под карточками и не мешает читать текст.
class BanquetPatternBackground extends StatelessWidget {
  const BanquetPatternBackground({super.key, required this.child});

  final Widget child;

  static const Color baseColor = Color(0xFFF4F7F5);

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        const Positioned.fill(
          child: ColoredBox(color: baseColor),
        ),
        const Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              image: DecorationImage(
                image: AssetImage('assets/images/italian_pattern.png'),
                repeat: ImageRepeat.repeat,
                scale: 2.2,
                opacity: 0.48,
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}
