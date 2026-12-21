import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// Закреплённая нижняя панель с кнопкой сохранения продукта.
/// Учитывает системные отступы (жестовая навигация) через [SafeArea].
class ProductSaveBar extends StatelessWidget {
  const ProductSaveBar({
    super.key,
    required this.saving,
    required this.onPressed,
  });

  final bool saving;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: saving ? null : onPressed,
            icon: const Icon(LucideIcons.save, size: 18),
            label: Text(saving ? 'Сохранение…' : 'Сохранить'),
          ),
        ),
      ),
    );
  }
}
