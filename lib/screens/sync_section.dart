import 'package:intl/intl.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../services/auth_service.dart';
import '../services/sync_service.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/backup_export_controls.dart';

/// Секция «Синхронизация» экрана «Настройки» (Этап 5):
/// облачная синхронизация по аккаунту Supabase, загрузка/скачивание,
/// время последнего обновления и резервные копии JSON.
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

  bool get _autoSync => DatabaseService.instance.getSettings().syncEnabled;
  bool _isSaving = false;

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
      // Локальный тумблер не меняет пользовательский updatedAt настроек,
      // чтобы не перекрывать более свежие облачные настройки (B3).
      await db.saveSettings(settings, touch: false);
      saved = true;
      if (!mounted) return;
      if (value) {
        if (_sync.isConfigured) {
          final result = await _sync.syncNow(silent: true);
          if (!mounted) return;
          setState(() {});
          _snack(result.message);
        } else {
          _snack(
              'Для автосинхронизации задайте SUPABASE_URL и SUPABASE_ANON_KEY при сборке (--dart-define)');
        }
      }
    } catch (_) {
      if (!mounted) return;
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

  // ---------- JSON-бэкап ----------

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
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall!;
    return ListenableBuilder(
      listenable: Listenable.merge([
        _sync,
        _auth.statusNotifier,
        DatabaseService.instance,
      ]),
      builder: (context, _) {
        final sync = _sync;
        final auth = _auth;
        final lastSync = sync.lastSyncAt;
        return Container(
          decoration: cardDecoration(context: context),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Синхронизация',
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
                    SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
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
                  style: small.copyWith(fontSize: 12, color: c.danger),
                ),
              ],
              const Divider(height: 16),
              const BackupExportControls(),
            ],
          ),
        );
      },
    );
  }
}