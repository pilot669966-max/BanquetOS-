import 'package:flutter/services.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../models/entitlement.dart';
import '../services/auth_service.dart';
import '../services/entitlement_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_links.dart';
import '../widgets/banquet_pattern_background.dart';

/// Экран активации доступа по лицензионному ключу (модель M0: B2B).
/// Внутри нет цен, покупок и платёжных ссылок: ключ выдаётся после оплаты
/// вне приложения.
class PaywallScreen extends StatefulWidget {
  const PaywallScreen({
    super.key,
    this.service,
    this.auth,
    this.onActivated,
  });

  /// Сервис права доступа (по умолчанию [EntitlementService.instance]).
  final EntitlementService? service;

  /// Сервис авторизации для выхода из аккаунта.
  final AuthService? auth;

  /// Вызывается после успешной активации ключа (для тестов/навигации).
  final VoidCallback? onActivated;

  @override
  State<PaywallScreen> createState() => _PaywallScreenState();
}

class _PaywallScreenState extends State<PaywallScreen> {
  late final EntitlementService _service;
  late final AuthService _auth;
  final TextEditingController _keyCtrl = TextEditingController();
  bool _busy = false;
  bool _refreshing = false;
  bool _loggingOut = false;
  String? _error;
  String? _success;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? EntitlementService.instance;
    _auth = widget.auth ?? AuthService.instance;
  }

  @override
  void dispose() {
    _keyCtrl.dispose();
    super.dispose();
  }

  Future<void> _activate() async {
    if (_busy || _refreshing || _loggingOut) return;
    final key = _keyCtrl.text.trim();
    if (key.isEmpty) {
      setState(() {
        _error = 'Введите ключ активации';
        _success = null;
      });
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _success = null;
    });
    try {
      final result = await _service.activate(key);
      if (!mounted) return;
      if (result.success) {
        _keyCtrl.clear();
        setState(() {
          _success = 'Ключ активирован. Доступ открыт.';
          _error = null;
        });
        widget.onActivated?.call();
      } else {
        setState(
          () => _error = result.errorMessage ?? 'Не удалось активировать ключ',
        );
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'Не удалось активировать ключ');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refreshEntitlement() async {
    if (_busy || _refreshing || _loggingOut) return;
    setState(() {
      _refreshing = true;
      _error = null;
      _success = null;
    });
    try {
      final result = await _service.refresh();
      if (!mounted) return;
      if (result.success) {
        setState(() {
          _success = 'Доступ подтверждён.';
          _error = null;
        });
        widget.onActivated?.call();
      } else {
        // Показываем причину отказа: ответ сервера или последнее состояние.
        setState(
          () => _error = result.errorMessage ??
              _service.snapshot.errorMessage ??
              'Не удалось проверить статус доступа',
        );
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'Не удалось проверить статус доступа');
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _logout() async {
    if (_busy || _refreshing || _loggingOut) return;
    setState(() => _loggingOut = true);
    try {
      await _auth.signOut();
    } finally {
      if (mounted) setState(() => _loggingOut = false);
    }
  }

  Future<void> _copy(String value, String message) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  String _statusHint(EntitlementSnapshot snapshot) {
    if (snapshot.status == EntitlementStatus.expired) {
      return 'Срок действия тарифа истёк. Введите новый ключ активации.';
    }
    if (snapshot.status == EntitlementStatus.active && snapshot.fromCache) {
      return 'Доступ подтверждён по сохранённым данным устройства.';
    }
    if (snapshot.errorCode == 'NETWORK_ERROR') {
      return 'Нет подключения к серверу. Для активации ключа нужен интернет.';
    }
    return 'Для продолжения работы активируйте лицензионный ключ, '
        'выданный после оплаты.';
  }

  Widget _activationCard(
    BuildContext context,
    EntitlementSnapshot snapshot,
  ) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    final email = _auth.userEmail;
    return Container(
      decoration: cardDecoration(context: context),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (email != null && email.isNotEmpty) ...[
            Text('Аккаунт: $email', style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
          ],
          Text(
            _statusHint(snapshot),
            key: const ValueKey('paywallStatusHint'),
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),
          TextField(
            key: const ValueKey('paywallKeyField'),
            controller: _keyCtrl,
            enabled: !_busy && !_refreshing && !_loggingOut,
            autocorrect: false,
            textCapitalization: TextCapitalization.characters,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _activate(),
            decoration: const InputDecoration(
              labelText: 'Ключ активации',
              prefixIcon: Icon(LucideIcons.keyRound, size: 18),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            _MessageBox(key: const ValueKey('paywallError'), text: _error!, isError: true),
          ],
          if (_success != null) ...[
            const SizedBox(height: 8),
            _MessageBox(key: const ValueKey('paywallSuccess'), text: _success!),
          ],
          if (_error == null &&
              snapshot.errorMessage != null &&
              snapshot.errorMessage!.isNotEmpty) ...[
            const SizedBox(height: 8),
            _MessageBox(
              key: const ValueKey('paywallSnapshotError'),
              text: snapshot.errorMessage!,
              isError: true,
            ),
          ],
          const SizedBox(height: 16),
          ElevatedButton(
            key: const ValueKey('paywallActivateButton'),
            onPressed: _busy || _refreshing || _loggingOut ? null : _activate,
            child: _busy
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: c.onAccent,
                    ),
                  )
                : const Text('Активировать'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const ValueKey('paywallRefreshButton'),
            onPressed:
                _busy || _refreshing || _loggingOut ? null : _refreshEntitlement,
            icon: _refreshing
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(LucideIcons.refreshCw, size: 16),
            label: Text(_refreshing ? 'Проверка…' : 'Проверить снова'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return BanquetPatternBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            child: ValueListenableBuilder<EntitlementSnapshot>(
              valueListenable: _service.stateNotifier,
              builder: (context, snapshot, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _PaywallHeader(),
                  const SizedBox(height: 16),
                  _activationCard(context, snapshot),
                  const SizedBox(height: 8),
                  _PaywallSupportCard(
                    onCopySupport: () => _copy(
                      AppLinks.supportEmail,
                      'Email поддержки скопирован',
                    ),
                    onCopyPrivacy: () => _copy(
                      AppLinks.privacyPolicyUrl,
                      'Ссылка на политику скопирована',
                    ),
                    onCopyTerms: () => _copy(
                      AppLinks.termsOfUseUrl,
                      'Ссылка на условия скопирована',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextButton.icon(
                    key: const ValueKey('paywallLogoutButton'),
                    onPressed:
                        _busy || _refreshing || _loggingOut ? null : _logout,
                    icon: const Icon(LucideIcons.logOut, size: 16),
                    label: Text(_loggingOut ? 'Выход…' : 'Выйти из аккаунта'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PaywallHeader extends StatelessWidget {
  const _PaywallHeader();

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    return Column(
      children: [
        Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(
            color: c.accent.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Icon(
            LucideIcons.shieldCheck,
            size: 28,
            color: c.accent,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          'Доступ к ${AppLinks.appName}',
          textAlign: TextAlign.center,
          style: theme.textTheme.headlineSmall,
        ),
        const SizedBox(height: 4),
        Text(
          'Активация лицензии',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _MessageBox extends StatelessWidget {
  const _MessageBox({
    super.key,
    required this.text,
    this.isError = false,
  });

  final String text;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    final bg = isError
        ? c.danger.withValues(alpha: 0.12)
        : c.badgeNewBg;
    final fg = isError ? c.danger : c.badgeNewText;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(kRadiusButton),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isError ? LucideIcons.alertTriangle : LucideIcons.check,
            size: 16,
            color: fg,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodySmall!.copyWith(color: fg),
            ),
          ),
        ],
      ),
    );
  }
}

/// Поддержка и правовые документы, доступные до оплаты/активации.
class _PaywallSupportCard extends StatelessWidget {
  const _PaywallSupportCard({
    required this.onCopySupport,
    required this.onCopyPrivacy,
    required this.onCopyTerms,
  });

  final VoidCallback onCopySupport;
  final VoidCallback onCopyPrivacy;
  final VoidCallback onCopyTerms;

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    return Container(
      decoration: cardDecoration(context: context),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Нужен ключ или помощь?',
            style: theme.textTheme.titleSmall!
                .copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          SelectableText(
            AppLinks.supportEmail,
            style: theme.textTheme.bodySmall!
                .copyWith(color: c.textSecondary),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const ValueKey('paywallCopySupportButton'),
            onPressed: onCopySupport,
            icon: const Icon(LucideIcons.mail, size: 16),
            label: const Text('Email поддержки'),
          ),
          const Divider(height: 24),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                key: const ValueKey('paywallPrivacyButton'),
                onPressed: onCopyPrivacy,
                child: const Text(AppLinks.privacyPolicyLabel),
              ),
              OutlinedButton(
                key: const ValueKey('paywallTermsButton'),
                onPressed: onCopyTerms,
                child: const Text(AppLinks.termsOfUseLabel),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Кнопка копирует ссылку — откройте её в браузере.',
            style: theme.textTheme.bodySmall!.copyWith(fontSize: 12.5),
          ),
        ],
      ),
    );
  }
}
