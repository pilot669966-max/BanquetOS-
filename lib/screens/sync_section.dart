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
import '../services/keys_service.dart';
import '../services/sync_service.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';

/// Секция «Синхронизация и ключи» экрана «Настройки» (Этап 5):
/// код кухни, автосинхронизация Supabase, загрузка/скачивание,
/// время последнего обновления, ключ Gemini и резервные копии JSON.
class SyncSection extends StatefulWidget {
  const SyncSection({super.key});

  @override
  State<SyncSection> createState() => _SyncSectionState();
}

class _SyncSectionState extends State<SyncSection> {
  late final TextEditingController _codeCtrl;
  bool _autoSync = false;

  @override
  void initState() {
    super.initState();
    _codeCtrl = TextEditingController(text: KeysService.instance.kitchenCode);
    _autoSync = DatabaseService.instance.getSettings().syncEnabled;
  }

  @override
  void dispose() {
    _codeCtrl.dispose();
    super.dispose();
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _saveCode() async {
    await KeysService.instance.setKitchenCode(_codeCtrl.text);
    setState(() {});
    _snack(_codeCtrl.text.trim().isEmpty
        ? 'Код кухни очищен'
        : 'Код кухни сохранен');
  }

  Future<void> _toggleAutoSync(bool value) async {
    final db = DatabaseService.instance;
    final settings = db.getSettings()..syncEnabled = value;
    await db.saveSettings(settings);
    if (!mounted) return;
    setState(() => _autoSync = value);
    if (value) {
      if (SyncService.instance.isConfigured) {
        final result = await SyncService.instance.syncNow(silent: true);
        if (!mounted) return;
        setState(() {});
        _snack(result.message);
      } else {
        _snack('Для автосинхронизации задайте код кухни и ключи Supabase в .env');
      }
    }
  }

  Future<void> _runSync(Future<SyncResult> Function() operation) async {
    final result = await operation();
    if (!mounted) return;
    setState(() {});
    _snack(result.message);
  }

  // ---------- Ключ Gemini ----------

  Future<void> _editGeminiKey() async {
    final ctrl = TextEditingController(text: KeysService.instance.geminiKey ?? '');
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ключ Gemini API'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Ключ хранится в защищенном хранилище устройства и имеет приоритет над .env.',
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            TextField(
              controller: ctrl,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'GEMINI_API_KEY'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('reset'),
            child: const Text('Сбросить к .env'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('save'),
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );
    if (action == 'reset') {
      await KeysService.instance.setGeminiKey(null);
    } else if (action == 'save' && ctrl.text.trim().isNotEmpty) {
      await KeysService.instance.setGeminiKey(ctrl.text);
    }
    ctrl.dispose();
    if (!mounted) return;
    setState(() {});
  }

  // ---------- Резервные копии JSON ----------

  Future<void> _exportJson() async {
    try {
      final data = DatabaseService.instance.exportAll();
      final dir = await getTemporaryDirectory();
      final stamp = DateFormat('yyyy-MM-dd_HHmm').format(DateTime.now());
      final file = File('${dir.path}/chefbook_backup_$stamp.json');
      await file.writeAsString(jsonEncode(data), flush: true);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          subject: 'Резервная копия ChefBook',
        ),
      );
    } catch (_) {
      _snack('Не удалось создать резервную копию');
    }
  }

  Future<void> _importJson() async {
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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Импорт резервной копии?'),
        content: const Text(
          'Записи из файла будут объединены с локальной базой: '
          'применятся более новые версии продуктов, рецептов и заказов.',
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
    final applied = await DatabaseService.instance.mergeAll(data);
    _snack('Импорт завершен, применено записей: $applied');
  }

  void _showSql() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Таблица chef_sync_data'),
        content: SingleChildScrollView(
          child: SelectableText(
            SyncService.createTableSql,
            style: const TextStyle(fontSize: 12.5, fontFeatures: AppTheme.tabularFigures),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Закрыть'),
          ),
        ],
      ),
    );
  }

  // ---------- UI ----------

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall!;
    return ListenableBuilder(
      listenable: SyncService.instance,
      builder: (context, _) {
        final sync = SyncService.instance;
        final keys = KeysService.instance;
        final lastSync = sync.lastSyncAt;
        final keyStatus = !keys.hasGeminiKey
            ? 'не задан'
            : (keys.geminiKeyIsCustom ? 'пользовательский' : 'из .env');
        return Container(
          decoration: cardDecoration(),
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Синхронизация и ключи',
                style: small.copyWith(
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _codeCtrl,
                decoration: InputDecoration(
                  labelText: 'Общий код кухни',
                  helperText: 'Одинаковый код на всех устройствах (id строки в облаке)',
                  helperStyle: small.copyWith(fontSize: 10.5),
                  suffixIcon: IconButton(
                    tooltip: 'Сохранить код',
                    icon: const Icon(LucideIcons.check, size: 18),
                    onPressed: _saveCode,
                  ),
                ),
                onSubmitted: (_) => _saveCode(),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text('Автосинхронизация', style: theme.textTheme.bodyMedium),
                subtitle: Text(
                  'Загружать изменения в облако через 8 с после правок',
                  style: small.copyWith(fontSize: 11),
                ),
                value: _autoSync,
                onChanged: _toggleAutoSync,
              ),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                      onPressed: sync.busy ? null : () => _runSync(SyncService.instance.upload),
                      icon: const Icon(LucideIcons.uploadCloud, size: 15),
                      label: const Text('Загрузить в облако'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                      onPressed: sync.busy ? null : () => _runSync(SyncService.instance.download),
                      icon: const Icon(LucideIcons.downloadCloud, size: 15),
                      label: const Text('Скачать из облака'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  if (sync.busy) ...[
                    const SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.accent),
                    ),
                    const SizedBox(width: 6),
                    Text('Синхронизация…', style: small.copyWith(fontSize: 11.5)),
                  ] else
                    Expanded(
                      child: Text(
                        lastSync == null
                            ? 'Синхронизация еще не выполнялась'
                            : 'Последнее обновление: '
                                '${AppFormats.date(lastSync)} '
                                '${DateFormat('HH:mm').format(lastSync)}',
                        style: AppTheme.number(small).copyWith(fontSize: 11.5),
                      ),
                    ),
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                    ),
                    onPressed: _showSql,
                    child: const Text('SQL таблицы', style: TextStyle(fontSize: 11.5)),
                  ),
                ],
              ),
              if (sync.lastError != null) ...[
                const SizedBox(height: 4),
                Text(
                  sync.lastError!,
                  style: small.copyWith(fontSize: 11, color: AppColors.danger),
                ),
              ],
              const Divider(height: 16),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Ключ Gemini: $keyStatus',
                      style: small.copyWith(fontSize: 11.5),
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                    ),
                    onPressed: _editGeminiKey,
                    child: const Text('Изменить', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
              const Divider(height: 16),
              Row(
                children: [
                  Expanded(
                    child: TextButton.icon(
                      onPressed: _exportJson,
                      icon: const Icon(LucideIcons.download, size: 15),
                      label: const Text('Экспорт JSON', style: TextStyle(fontSize: 12.5)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextButton.icon(
                      onPressed: _importJson,
                      icon: const Icon(LucideIcons.upload, size: 15),
                      label: const Text('Импорт JSON', style: TextStyle(fontSize: 12.5)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}