import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../data/database_service.dart';
import '../services/backup_export_service.dart';
import '../theme/app_theme.dart';

/// Проверяет метаданные и структуру файла бэкапа перед импортом.
/// Возвращает текст ошибки для пользователя или null, если файл подходит.
String? _validateBackupPayload(Map<String, dynamic> data) {
  final meta = data['_meta'];
  if (meta is! Map || meta['app'] != backupAppName) {
    return 'Файл не является резервной копией BanquetOS';
  }
  if (meta['formatVersion'] != backupFormatVersion) {
    return 'Несовместимая версия формата резервной копии';
  }
  for (final key in backupCollectionKeys) {
    if (data[key] is! List) return 'Некорректная структура резервной копии';
  }
  // `priceHistory` — опциональная коллекция (старые бэкапы без неё читаются),
  // поэтому обязательной проверкой не является; при наличии она передаётся в
  // mergeAll как есть.
  if (data['settings'] is! Map) {
    return 'Некорректная структура резервной копии';
  }
  return null;
}

/// Копия данных бэкапа без служебных полей синхронизации, привязанных к
/// устройству: `settings.lastSyncAt` (время последней синхронизации) и
/// `settings.syncEnabled` (локальный переключатель). Эти значения не должны
/// приходить из чужого файла, чтобы не сбить локальное состояние синка.
/// Пользовательские настройки и коллекции (products, priceHistory и т.д.)
/// при этом сохраняются целиком.
Map<String, dynamic> _stripBackupServiceSettings(Map<String, dynamic> data) {
  final result = Map<String, dynamic>.of(data);
  final settings = data['settings'];
  if (settings is Map) {
    result['settings'] = Map<String, dynamic>.from(settings)
      ..remove('lastSyncAt')
      ..remove('syncEnabled');
  }
  return result;
}

/// Кнопки «Экспорт JSON» / «Импорт JSON» с пояснением перед экспортом.
class BackupExportControls extends StatefulWidget {
  const BackupExportControls({super.key});

  @override
  State<BackupExportControls> createState() => _BackupExportControlsState();
}

class _BackupExportControlsState extends State<BackupExportControls> {
  bool _exporting = false;
  bool _importing = false;

  bool get _busy => _exporting || _importing;

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _exportJson() async {
    if (_busy) return;
    final now = DateTime.now();
    final fileName = buildBackupFileName(now);
    final dateLabel = DateFormat('dd.MM.yyyy HH:mm').format(now);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Экспорт резервной копии'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Файл: $fileName',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              const Text(
                'После нажатия «Экспортировать» откроется системное окно '
                '«Поделиться». Выберите «Сохранить в файлы», «Диск» или '
                'отправьте файл себе. Временная копия в кеше приложения '
                'сама не сохраняется навсегда.',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Экспортировать'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _exporting = true);
    try {
      final data = DatabaseService.instance.exportAll();
      final payload = buildBackupPayload(data, now: now);
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/$fileName');
      await file.writeAsString(jsonEncode(payload), flush: true);
      final result = await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'application/json')],
          subject: 'Резервная копия BanquetOS от $dateLabel ($fileName)',
          text: 'Файл резервной копии BanquetOS: $fileName (от $dateLabel). '
              'Сохраните его в «Файлы» или на «Диск».',
          title: 'Сохранить резервную копию BanquetOS',
        ),
      );
      if (!mounted) return;
      if (result.status == ShareResultStatus.dismissed) {
        _snack('Экспорт отменён');
      } else if (result.status == ShareResultStatus.unavailable) {
        _snack('Не удалось открыть окно «Поделиться»');
      } else {
        _snack('Экспорт завершён: $fileName');
      }
    } catch (_) {
      _snack('Не удалось создать резервную копию');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _importJson() async {
    if (_busy) return;
    setState(() => _importing = true);
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (file == null || !mounted) return;
      final Uint8List bytes;
      try {
        bytes = await file.readAsBytes();
      } catch (_) {
        _snack('Не удалось прочитать файл «${file.name}»');
        return;
      }
      if (!mounted) return;
      final Map<String, dynamic> data;
      try {
        data = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      } catch (_) {
        _snack('Файл поврежден: не удалось разобрать JSON');
        return;
      }
      final validationError = _validateBackupPayload(data);
      if (validationError != null) {
        _snack(validationError);
        return;
      }
      final exportedAt = parseBackupExportedAt(data);
      final copyDateLine = exportedAt == null
          ? ''
          : '\n\nДата резервной копии: '
              '${DateFormat('dd.MM.yyyy HH:mm').format(exportedAt.toLocal())}';
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Импорт резервной копии?'),
          content: Text(
            'Записи из файла будут объединены с локальной базой: '
            'применятся более новые версии продуктов, рецептов и заказов.'
            '$copyDateLine',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Отмена'),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Импортировать'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final applied = await DatabaseService.instance.mergeAll(
        _stripBackupServiceSettings(data),
      );
      if (!mounted) return;
      _snack('Импорт завершен, применено записей: $applied');
    } catch (_) {
      _snack('Не удалось импортировать резервную копию');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Widget _busyIcon(BuildContext context, IconData icon, bool busy) {
    if (busy) {
      return SizedBox(
        width: 14,
        height: 14,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: AppThemeColors.of(context).accent,
        ),
      );
    }
    return Icon(icon, size: 15);
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: TextButton.icon(
            onPressed: _busy ? null : _exportJson,
            icon: _busyIcon(context, LucideIcons.download, _exporting),
            label: const Text('Экспорт JSON', style: TextStyle(fontSize: 13)),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: TextButton.icon(
            onPressed: _busy ? null : _importJson,
            icon: _busyIcon(context, LucideIcons.upload, _importing),
            label: const Text('Импорт JSON', style: TextStyle(fontSize: 13)),
          ),
        ),
      ],
    );
  }
}
