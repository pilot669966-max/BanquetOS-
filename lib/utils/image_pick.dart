import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../models/scan_batch.dart';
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

/// Лимит одного фото — совпадает с лимитом inline-данных Gemini (15 МБ).
const int _maxImageBytes = 15 * 1024 * 1024;

/// Лимит суммарного размера выбранных фото, чтобы не переполнять память.
const int _maxTotalImageBytes = 30 * 1024 * 1024;

/// Определяет MIME изображения по сигнатуре первых байтов, а не по расширению.
/// Поддерживаемые типы синхронизированы с `GeminiService._imageMime`.
String? detectImageMime(List<int> bytes) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF) {
    return 'image/jpeg';
  }
  if (bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0D &&
      bytes[5] == 0x0A &&
      bytes[6] == 0x1A &&
      bytes[7] == 0x0A) {
    return 'image/png';
  }
  if (bytes.length >= 12 &&
      _ascii(bytes, 0, 4) == 'RIFF' &&
      _ascii(bytes, 8, 4) == 'WEBP') {
    return 'image/webp';
  }
  if (bytes.length >= 12 && _ascii(bytes, 4, 4) == 'ftyp') {
    const heicBrands = {'heic', 'heix', 'hevc', 'hevx', 'heim', 'heis', 'hevm', 'hevs'};
    const heifBrands = {'mif1', 'msf1', 'heif'};
    final end = bytes.length < 64 ? bytes.length : 64;
    for (var offset = 8; offset + 4 <= end; offset += 4) {
      final brand = _ascii(bytes, offset, 4);
      if (heicBrands.contains(brand)) return 'image/heic';
      if (heifBrands.contains(brand)) return 'image/heif';
    }
  }
  return null;
}

String _ascii(List<int> bytes, int offset, int length) {
  if (offset + length > bytes.length) return '';
  return String.fromCharCodes(bytes.sublist(offset, offset + length));
}

String _extensionForMime(String mime) {
  switch (mime) {
    case 'image/png':
      return 'png';
    case 'image/webp':
      return 'webp';
    case 'image/heic':
      return 'heic';
    case 'image/heif':
      return 'heif';
    default:
      return 'jpg';
  }
}

Future<List<int>> _readHeader(File file) async {
  final raf = await file.open();
  try {
    return await raf.read(64);
  } finally {
    await raf.close();
  }
}

bool _matchesExtension(String path, String mime) {
  final base = path.split('/').last.split('\\').last.toLowerCase();
  final dot = base.lastIndexOf('.');
  final ext = dot < 0 ? '' : base.substring(dot + 1);
  if (mime == 'image/jpeg') return ext == 'jpg' || ext == 'jpeg';
  return ext == _extensionForMime(mime);
}

/// Проверяет содержимое файла и приводит расширение к реальному формату,
/// чтобы `GeminiService` (определяющий MIME по пути) получал верный тип.
/// Возвращает null для неподдерживаемого формата.
Future<File?> _normalizeImageFile(File file) async {
  final mime = detectImageMime(await _readHeader(file));
  if (mime == null) return null;
  if (_matchesExtension(file.path, mime)) return file;
  final target = '${file.path}.${_extensionForMime(mime)}';
  try {
    return await file.rename(target);
  } on FileSystemException {
    try {
      return await file.copy(target);
    } on FileSystemException {
      return file;
    }
  }
}

void _showScanError(ScaffoldMessengerState messenger, String message) {
  messenger.showSnackBar(SnackBar(content: Text(message)));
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
    if (picked == null) return null;
    final file = File(picked.path);
    if (await file.length() > _maxImageBytes) {
      if (context.mounted) {
        _showScanError(
          ScaffoldMessenger.of(context),
          'Фото слишком большое (более 15 МБ).',
        );
      }
      return null;
    }
    final normalized = await _normalizeImageFile(file);
    if (normalized == null) {
      if (context.mounted) {
        _showScanError(
          ScaffoldMessenger.of(context),
          'Формат фото не поддерживается. Используйте JPEG, PNG, WebP или HEIC.',
        );
      }
      return null;
    }
    return normalized;
  } catch (_) {
    if (context.mounted) {
      _showScanError(
        ScaffoldMessenger.of(context),
        'Не удалось получить фото. Проверьте доступ к камере/галерее.',
      );
    }
    return null;
  }
}

/// Пакетный выбор до [limit] фото из галереи (для мультимодального запроса Gemini).
/// Фото сверх лимита по размеру или неподдерживаемого формата пропускаются.
/// При отмене возвращает пустой список, при ошибке показывает snackbar.
Future<List<ScanImage>> pickScanImages(BuildContext context, {int limit = 10}) async {
  try {
    if (limit <= 0) return [];
    final picked = await ImagePicker().pickMultiImage(
      maxWidth: 1280,
      maxHeight: 1280,
      imageQuality: 80,
      limit: limit,
    );
    final limited = picked.take(limit).toList();
    final nameCounts = <String, int>{};
    final result = <ScanImage>[];
    var totalBytes = 0;
    var skippedLarge = false;
    var skippedFormat = false;
    for (var i = 0; i < limited.length; i++) {
      final file = limited[i];
      final source = File(file.path);
      final length = await source.length();
      if (length > _maxImageBytes || totalBytes + length > _maxTotalImageBytes) {
        skippedLarge = true;
        continue;
      }
      final normalized = await _normalizeImageFile(source);
      if (normalized == null) {
        skippedFormat = true;
        continue;
      }
      totalBytes += length;
      final rawName = file.name.trim();
      final baseName = rawName.isEmpty ? 'Фото ${result.length + 1}' : rawName;
      final count = (nameCounts[baseName] ?? 0) + 1;
      nameCounts[baseName] = count;
      result.add(ScanImage(
        file: normalized,
        name: count == 1 ? baseName : '$baseName ($count)',
      ));
    }
    if (skippedLarge || skippedFormat) {
      final reasons = <String>[
        if (skippedLarge) 'превышен допустимый размер (до 15 МБ на фото и 30 МБ суммарно)',
        if (skippedFormat) 'неподдерживаемый формат файла',
      ];
      if (context.mounted) {
        _showScanError(
          ScaffoldMessenger.of(context),
          'Часть фото пропущена: ${reasons.join('; ')}.',
        );
      }
    }
    return result;
  } catch (_) {
    if (context.mounted) {
      _showScanError(
        ScaffoldMessenger.of(context),
        'Не удалось получить фото. Проверьте доступ к галерее.',
      );
    }
    return [];
  }
}