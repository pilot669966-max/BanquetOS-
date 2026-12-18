import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// Нижний лист выбора источника фото: камера или галерея.
Future<ImageSource?> showScanSourceSheet(BuildContext context, {String title = 'Источник фото'}) {
  return showModalBottomSheet<ImageSource>(
    context: context,
    backgroundColor: AppColors.card,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(kRadiusCard)),
    ),
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(title, style: Theme.of(ctx).textTheme.titleMedium),
          ),
          ListTile(
            leading: const Icon(LucideIcons.camera, color: AppColors.accent),
            title: const Text('Сделать фото (камера)'),
            minTileHeight: kMinTouchTarget,
            onTap: () {
              FocusManager.instance.primaryFocus?.unfocus();
              Navigator.of(ctx).pop(ImageSource.camera);
            },
          ),
          ListTile(
            leading: const Icon(LucideIcons.image, color: AppColors.accent),
            title: const Text('Выбрать из галереи'),
            minTileHeight: kMinTouchTarget,
            onTap: () {
              FocusManager.instance.primaryFocus?.unfocus();
              Navigator.of(ctx).pop(ImageSource.gallery);
            },
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}

/// Выбор фото с ограничением размера (для мультимодального запроса Gemini).
/// При ошибке показывает snackbar и возвращает null.
Future<File?> pickScanImage(BuildContext context, ImageSource source) async {
  try {
    final picked = await ImagePicker().pickImage(
      source: source,
      maxWidth: 1280,
      maxHeight: 1280,
      imageQuality: 80,
    );
    return picked == null ? null : File(picked.path);
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось получить фото. Проверьте доступ к камере/галерее.')),
      );
    }
    return null;
  }
}