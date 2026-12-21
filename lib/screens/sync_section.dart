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
import '../services/auth_service.dart';
import '../services/keys_service.dart';
import '../services/sync_service.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';

/// Диалог ввода ключа Gemini. Контроллер живёт в State диалога и
/// освобождается после завершения анимации закрытия, а не во время неё.
class _GeminiKeyDialog extends StatefulWidget {
  const _GeminiKeyDialog();

  @override
  State<_GeminiKeyDialog> createState() => _GeminiKeyDialogState();
}

class _GeminiKeyDialogState extends State<_GeminiKeyDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: KeysService.instance.geminiKey ?? '');
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _close([String? action]) {
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop(
      action == null ? null : (action: action, text: _ctrl.text),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Ключ Gemini API'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Ключ хранится в защищенном хранилище устройства и имеет приоритет над .env.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _ctrl,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'GEMINI_API_KEY'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => _close(),
          child: const Text('Отмена'),
        ),
        TextButton(
          onPressed: () => _close('reset'),
          child: const Text('Сбросить к .env'),
        ),
        TextButton(
          onPressed: () => _close('save'),
          child: const Text('Сохранить'),
        ),
      ],
    );
  }
}

/// Секция «Синхронизация и ключи» экрана «Настройки» (Этап 5):
/// облачная синхронизация по аккаунту Supabase, загрузка/скачивание,
/// время последнего обновления, ключ Gemini и резервные копии JSON.
class SyncSection extends StatefulWidget {
  const SyncSection({super.key, this.auth, this.sync});

  final AuthService? auth;
  final SyncService? sync;

  @override
  State<SyncSection> createState() => _SyncSectionState();
}

class _SyncSectionState extends State<SyncSection> {
  AuthService get _auth => widget.auth ?? AuthService.instance;
  SyncService get _sync => widget.sync ?? SyncService.instance;

  bool _autoSync = false;
  bool _isSaving = false;
  bool _isImporting = false;
  bool _isKeyBusy = false;

  @override
  void initState() {
    super.initState();
    _autoSync = DatabaseService.instance.getSettings().syncEnabled;
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _toggleAutoSync(bool value) async {
    if (!_auth.isLoggedIn) {
      _snack('Войдите в аккаунт, чтобы включить синхронизацию');
      return;
    }
    if (_isSaving) return;
    final db = DatabaseService.instance;
    var saved = false;
    setState(() => _isSaving = true);
    try {
      final settings = db.getSettings()..syncEnabled = value;
      await db.saveSettings(settings);
      saved = true;
      if (!mounted) return;
      setState(() => _autoSync = db.getSettings().syncEnabled);
      if (value) {
        if (_sync.isConfigured) {
          final result = await _sync.syncNow(silent: true);
          if (!mounted) return;
          setState(() {});
          _snack(result.message);
        } else {
          _snack(
              'Для автосинхронизации задайте SUPABASE_URL и SUPABASE_ANON_KEY в .env');
        }
      }
    } catch (_) {
      if (!mounted) return;
      if (!saved) {
        // Переключатель показываем по фактически сохранённому значению.
        setState(() => _autoSync = db.getSettings().syncEnabled);
      }
      _snack(saved
          ? 'Не удалось выполнить синхронизацию'
          : 'Не удалось изменить настройку синхронизации');
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _runSync(Future<SyncResult> Function() operation) async {
    if (_isSaving) return;
    setState(() => _isSaving = true);
    try {
      final result = await operation();
      if (!mounted) return;
      setState(() {});
      _snack(result.message);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  // ---------- Ключ Gemini ----------

  Future<void> _editGeminiKey() async {
    if (_isKeyBusy) return;
    final result = await showDialog<({String action, String text})>(
      context: context,
      builder: (_) => const _GeminiKeyDialog(),
    );
    if (result == null || !mounted) return;
    setState(() => _isKeyBusy = true);
    try {
      if (result.action == 'reset') {
        await KeysService.instance.setGeminiKey(null);
      } else if (result.action == 'save' && result.text.trim().isNotEmpty) {
        await KeysService.instance.setGeminiKey(result.text);
      }
      if (!mounted) return;
      setState(() {});
    } catch (_) {
      _snack('Не удалось сохранить ключ Gemini');
    } finally {
      if (mounted) setState(() => _isKeyBusy = false);
    }
  }

  // ---------- Резервные копии JSON ----------

  Future<void> _exportJson() async {
    try {
      final data = DatabaseService.instance.exportAll();
      final dir = await getTemporaryDirectory();
      final stamp = DateFormat('yyyy-MM-dd_HHmm').format(DateTime.now());
      final file = File('${dir.path}/banquetos_backup_$stamp.json');
      await file.writeAsString(jsonEncode(data), flush: true);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          subject: 'Резервная копия BanquetOS',
        ),
      );
    } catch (_) {
      _snack('Не удалось создать резервную копию');
    }
  }

  Future<void> _importJson() async {
    if (_isImporting) return;
    setState(() => _isImporting = true);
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
      if (!mounted) return;
      _snack('Импорт завершен, применено записей: $applied');
    } catch (_) {
      _snack('Не удалось импортировать резервную копию');
    } finally {
      if (mounted) setState(() => _isImporting = false);
    }
  }

  void _showSql() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Таблица chef_sync_data'),
        content: SingleChildScrollView(
          child: SelectableText(
            SyncService.createTableSql,
            style: const TextStyle(fontSize: 13, fontFeatures: AppTheme.tabularFigures),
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
      listenable: Listenable.merge([_sync, _auth.statusNotifier]),
      builder: (context, _) {
        final sync = _sync;
        final auth = _auth;
        final keys = KeysService.instance;
        final lastSync = sync.lastSyncAt;
        final keyStatus = !keys.hasGeminiKey
            ? 'не задан'
            : (keys.geminiKeyIsCustom ? 'пользовательский' : 'из .env');
        return Container(
          decoration: cardDecoration(),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Синхронизация и ключи',
                style: theme.textTheme.titleSmall!.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(
                auth.isLoggedIn
                    ? 'Синхронизация привязана к аккаунту: ${auth.userEmail ?? 'аккаунт'}'
                    : 'Войдите в аккаунт в карточке «Аккаунт», чтобы включить синхронизацию',
                style: small.copyWith(fontSize: 12.5),
              ),
              // Material-обёртка: карточка красит фон через BoxDecoration,
              // иначе ink-эффект ListTile не виден (assert в debug).
              Material(
                type: MaterialType.transparency,
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text('Автосинхронизация', style: theme.textTheme.bodyMedium),
                  subtitle: Text(
                    'Загружать изменения в аккаунт через 8 с после правок',
                    style: small.copyWith(fontSize: 12),
                  ),
                  value: auth.isLoggedIn && _autoSync,
                  onChanged: _isSaving ? null : _toggleAutoSync,
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                      onPressed: !auth.isLoggedIn || sync.busy || _isSaving
                          ? null
                          : () => _runSync(() => sync.upload()),
                      icon: const Icon(LucideIcons.uploadCloud, size: 15),
                      label: const Text('В облако'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                      onPressed: !auth.isLoggedIn || sync.busy || _isSaving
                          ? null
                          : () => _runSync(() => sync.download()),
                      icon: const Icon(LucideIcons.downloadCloud, size: 15),
                      label: const Text('Из облака'),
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
                    Text('Синхронизация…', style: small.copyWith(fontSize: 12.5)),
                  ] else
                    Expanded(
                      child: Text(
                        lastSync == null
                            ? 'Синхронизация еще не выполнялась'
                            : 'Последнее обновление: '
                                '${AppFormats.date(lastSync)} '
                                '${DateFormat('HH:mm').format(lastSync)}',
                        style: AppTheme.number(small).copyWith(fontSize: 12.5),
                      ),
                    ),
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                    ),
                    onPressed: _showSql,
                    child: const Text('SQL таблицы', style: TextStyle(fontSize: 12.5)),
                  ),
                ],
              ),
              if (sync.lastError != null) ...[
                const SizedBox(height: 4),
                Text(
                  sync.lastError!,
                  style: small.copyWith(fontSize: 12, color: AppColors.danger),
                ),
              ],
              const Divider(height: 16),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Ключ Gemini: $keyStatus',
                      style: small.copyWith(fontSize: 12.5),
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                    ),
                    onPressed: _isKeyBusy ? null : _editGeminiKey,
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
                      label: const Text('Экспорт JSON', style: TextStyle(fontSize: 13)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextButton.icon(
                      onPressed: _isImporting ? null : _importJson,
                      icon: const Icon(LucideIcons.upload, size: 15),
                      label: const Text('Импорт JSON', style: TextStyle(fontSize: 13)),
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