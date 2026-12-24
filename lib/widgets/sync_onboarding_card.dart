import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../screens/auth/auth_screen.dart';
import '../services/auth_service.dart';
import '../services/sync_service.dart';
import '../theme/app_theme.dart';

/// Ненавязчивая подсказка в «Настройках»: привязать аккаунт и включить
/// автосинхронизацию, чтобы не потерять данные при удалении приложения
/// или смене устройства. Не блокирует работу; скрывается, когда всё включено.
class SyncOnboardingCard extends StatefulWidget {
  const SyncOnboardingCard({super.key, this.auth, this.sync});

  final AuthService? auth;
  final SyncService? sync;

  @override
  State<SyncOnboardingCard> createState() => _SyncOnboardingCardState();
}

class _SyncOnboardingCardState extends State<SyncOnboardingCard> {
  AuthService get _auth => widget.auth ?? AuthService.instance;
  SyncService get _sync => widget.sync ?? SyncService.instance;

  bool _enabling = false;

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  void _openAuth() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => AuthScreen(service: _auth)),
    );
  }

  Future<void> _enableSync() async {
    if (_enabling) return;
    if (!_sync.isConfigured) {
      _snack(
        'Для автосинхронизации задайте SUPABASE_URL и SUPABASE_ANON_KEY '
        'при сборке (--dart-define)',
      );
      return;
    }
    setState(() => _enabling = true);
    final db = DatabaseService.instance;
    var saved = false;
    try {
      final settings = db.getSettings()..syncEnabled = true;
      // Локальный тумблер не меняет пользовательский updatedAt настроек,
      // чтобы не перекрывать более свежие облачные настройки.
      await db.saveSettings(settings, touch: false);
      saved = true;
      if (!mounted) return;
      final result = await _sync.syncNow(silent: true);
      if (!mounted) return;
      _snack(result.message);
    } catch (_) {
      if (!mounted) return;
      _snack(
        saved
            ? 'Не удалось выполнить синхронизацию'
            : 'Не удалось включить синхронизацию',
      );
    } finally {
      if (mounted) setState(() => _enabling = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([
        _auth.statusNotifier,
        DatabaseService.instance,
        _sync,
      ]),
      builder: (context, _) {
        final loggedIn = _auth.isLoggedIn;
        final syncEnabled =
            DatabaseService.instance.getSettings().syncEnabled;
        if (loggedIn && syncEnabled) return const SizedBox.shrink();
        return Container(
          decoration: cardDecoration(context: context),
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: c.badgeNewBg,
                      borderRadius: BorderRadius.circular(kRadiusButton),
                    ),
                    child: Icon(
                      loggedIn
                          ? LucideIcons.uploadCloud
                          : LucideIcons.shieldCheck,
                      size: 18,
                      color: c.badgeNewText,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          loggedIn
                              ? 'Резервная копия в облаке'
                              : 'Сохраните данные в облаке',
                          style: theme.textTheme.titleSmall!
                              .copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          loggedIn
                              ? 'Включите автосинхронизацию, чтобы копия '
                                  'сохранялась в облаке.'
                              : 'Данные хранятся только на этом устройстве. '
                                  'Войдите или зарегистрируйтесь, чтобы не '
                                  'потерять их при удалении приложения или '
                                  'смене телефона.',
                          style: theme.textTheme.bodySmall!.copyWith(
                            fontSize: 12.5,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                key: ValueKey(
                  loggedIn
                      ? 'syncOnboardingEnableButton'
                      : 'syncOnboardingLoginButton',
                ),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  textStyle: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onPressed: _enabling
                    ? null
                    : (loggedIn ? _enableSync : _openAuth),
                icon: _enabling
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        loggedIn ? LucideIcons.uploadCloud : LucideIcons.logIn,
                        size: 16,
                      ),
                label: Text(
                  loggedIn
                      ? (_enabling
                          ? 'Включение…'
                          : 'Включить синхронизацию')
                      : 'Войти',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
