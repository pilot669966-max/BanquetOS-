import 'package:flutter/services.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/auth_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/app_links.dart';
import '../../widgets/app_logo.dart';
import '../../widgets/banquet_pattern_background.dart';
import 'replace_device_dialog.dart';
import 'reset_sent_card.dart';

/// Экран входа/регистрации по email и паролю.
/// Показывается AuthGate, когда триал истёк и нет входа.
class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key, this.service, this.notice});

  final AuthService? service;
  final String? notice;

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  late final AuthService _service;
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final GlobalKey<FormFieldState<String>> _emailFieldKey =
      GlobalKey<FormFieldState<String>>();
  final TextEditingController _emailCtrl = TextEditingController();
  final TextEditingController _passwordCtrl = TextEditingController();

  bool _register = false;
  bool _obscure = true;
  bool _rememberMe = true;
  bool _busy = false;
  bool _resending = false;
  bool _resetting = false;

  /// Email, ожидающий подтверждения после регистрации без сессии.
  String? _pendingEmail;

  /// Email, на который отправлено письмо сброса пароля.
  String? _resetSentEmail;

  /// Последнее показанное значение notice, чтобы не дублировать SnackBar.
  String? _lastNoticeShown;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? AuthService.instance;
    _scheduleNotice(widget.notice);
  }

  @override
  void didUpdateWidget(covariant AuthScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.notice != widget.notice) {
      _scheduleNotice(widget.notice);
    }
  }

  void _scheduleNotice(String? notice) {
    final text = notice?.trim() ?? '';
    if (text.isEmpty || text == _lastNoticeShown) return;
    _lastNoticeShown = text;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _snack(text);
    });
  }

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  static final RegExp _emailRe = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  String? _validateEmail(String? value) {
    final v = (value ?? '').trim();
    if (v.isEmpty) return 'Введите email';
    return _emailRe.hasMatch(v) ? null : 'Некорректный email';
  }

  String? _validatePassword(String? value) {
    final v = value ?? '';
    if (v.isEmpty) return 'Введите пароль';
    if (v.length < 6) return 'Пароль не короче 6 символов';
    return null;
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _copyLink(String value, String message) async {
    await Clipboard.setData(ClipboardData(text: value));
    _snack(message);
  }

  Future<void> _submit() async {
    if (_busy || _resetting) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    final email = _emailCtrl.text.trim();
    final password = _passwordCtrl.text;
    try {
      final result = _register
          ? await _service.signUp(email, password, rememberMe: _rememberMe)
          : await _service.signIn(email, password, rememberMe: _rememberMe);
      if (!mounted) return;
      if (result.success) {
        // Регистрация без сессии: показываем постоянный блок подтверждения.
        if (result.emailConfirmationRequired) {
          setState(() => _pendingEmail = email);
          return;
        }
        // Информационное сообщение (например, о подтверждении email).
        if (result.errorMessage != null) _snack(result.errorMessage!);
        // Если экран открыт поверх приложения (из баннера/настроек) — закрываем;
        // корневой экран переключит AuthGate по statusNotifier.
        if (Navigator.of(context).canPop()) Navigator.of(context).pop();
      } else if (result.errorCode == 'DEVICE_LIMIT_EXCEEDED') {
        // Снимаем блокировку формы, пока открыт диалог замены устройства.
        setState(() => _busy = false);
        final replaced = await showReplaceDeviceDialog(
          context,
          email: email,
          onConfirm: () async => _service.replaceDevice(
            email,
            password,
            rememberMe: _rememberMe,
          ),
        );
        if (!mounted) return;
        if (replaced) {
          if (Navigator.of(context).canPop()) Navigator.of(context).pop();
        }
      } else {
        _snack(result.errorMessage ?? 'Не удалось выполнить вход');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resendConfirmation() async {
    final email = _pendingEmail;
    if (email == null || _resending) return;
    setState(() => _resending = true);
    try {
      final result = await _service.resendConfirmation(email);
      if (!mounted) return;
      _snack(result.success
          ? (result.errorMessage ?? 'Письмо отправлено повторно')
          : (result.errorMessage ?? 'Не удалось отправить письмо'));
    } finally {
      if (mounted) setState(() => _resending = false);
    }
  }

  Future<void> _requestPasswordReset() async {
    if (_busy || _resetting) return;
    final email = _emailCtrl.text.trim();
    // Для сброса пароля проверяется только email.
    if (!(_emailFieldKey.currentState?.validate() ?? false)) return;
    FocusScope.of(context).unfocus();
    setState(() => _resetting = true);
    try {
      final result = await _service.requestPasswordReset(email);
      if (!mounted) return;
      if (result.success) {
        setState(() => _resetSentEmail = email);
      } else {
        _snack(result.errorMessage ?? 'Не удалось отправить письмо');
      }
    } finally {
      if (mounted) setState(() => _resetting = false);
    }
  }

  void _backToLoginFromReset() {
    setState(() {
      _resetSentEmail = null;
      _register = false;
    });
  }

  void _goToLogin() {
    setState(() {
      _register = false;
      _pendingEmail = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    return BanquetPatternBackground(
      child: Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 8),
              const _AuthHeader(),
              const SizedBox(height: 12),
              const _CloudBackupHint(),
              const SizedBox(height: 16),
              if (_resetSentEmail != null)
                ResetSentCard(
                  email: _resetSentEmail!,
                  onBack: _backToLoginFromReset,
                )
              else if (_pendingEmail != null)
                _buildPendingEmail()
              else
                _buildAccountForm(theme, c),
              const SizedBox(height: 16),
              const _OfflineHint(),
            ],
          ),
        ),
      ),
      ),
    );
  }

  Widget _buildPendingEmail() {
    return _PendingEmailCard(
      email: _pendingEmail!,
      resending: _resending,
      onResend: _resendConfirmation,
      onGoToLogin: _goToLogin,
    );
  }

  Widget _buildAccountForm(ThemeData theme, AppThemeColors c) {
    return Container(
      decoration: cardDecoration(context: context),
      padding: const EdgeInsets.all(16),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: _SegmentButton(
                    label: 'Вход',
                    selected: !_register,
                    onTap: () => setState(() => _register = false),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _SegmentButton(
                    label: 'Регистрация',
                    selected: _register,
                    onTap: () => setState(() => _register = true),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            TextFormField(
              key: _emailFieldKey,
              controller: _emailCtrl,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              autocorrect: false,
              enabled: !_busy && !_resetting,
              decoration: const InputDecoration(
                labelText: 'Email',
                prefixIcon: Icon(LucideIcons.mail, size: 18),
              ),
              validator: _validateEmail,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _passwordCtrl,
              obscureText: _obscure,
              enabled: !_busy && !_resetting,
              textInputAction: TextInputAction.done,
              onFieldSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: 'Пароль',
                prefixIcon: const Icon(LucideIcons.lock, size: 18),
                suffixIcon: IconButton(
                  tooltip: _obscure ? 'Показать пароль' : 'Скрыть пароль',
                  icon: Icon(
                    _obscure ? LucideIcons.eye : LucideIcons.eyeOff,
                    size: 18,
                  ),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
              validator: _validatePassword,
            ),
            const SizedBox(height: 8),
            _RememberMeRow(
              value: _rememberMe,
              enabled: !_busy && !_resetting,
              onChanged: (v) => setState(() => _rememberMe = v),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: _busy || _resetting ? null : _submit,
              child: _busy
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: c.onAccent,
                      ),
                    )
                  : Text(_register ? 'Зарегистрироваться' : 'Войти'),
            ),
            if (!_register) ...[
              const SizedBox(height: 8),
              TextButton(
                onPressed: _busy || _resetting ? null : _requestPasswordReset,
                child: const Text('Забыли пароль?'),
              ),
            ],
            if (_register) ...[
              const SizedBox(height: 8),
              Text(
                'После регистрации на указанный email придёт письмо '
                'для подтверждения.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  TextButton(
                    key: const ValueKey('authPrivacyButton'),
                    onPressed: _busy || _resetting
                        ? null
                        : () => _copyLink(
                              AppLinks.privacyPolicyUrl,
                              'Ссылка на политику скопирована',
                            ),
                    child: const Text(AppLinks.privacyPolicyLabel),
                  ),
                  TextButton(
                    key: const ValueKey('authTermsButton'),
                    onPressed: _busy || _resetting
                        ? null
                        : () => _copyLink(
                              AppLinks.termsOfUseUrl,
                              'Ссылка на условия скопирована',
                            ),
                    child: const Text(AppLinks.termsOfUseLabel),
                  ),
                ],
              ),
              Text(
                'Кнопки копируют ссылку для открытия в браузере.',
                style: theme.textTheme.bodySmall!.copyWith(fontSize: 12),
              ),
            ],
          ],
        ),
      ),
    );
  }

}

/// Пояснение, зачем нужен аккаунт: облачная копия и перенос на устройство.
class _CloudBackupHint extends StatelessWidget {
  const _CloudBackupHint();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.badgeNewBg,
        borderRadius: BorderRadius.circular(kRadiusCard),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            LucideIcons.uploadCloud,
            size: 16,
            color: c.badgeNewText,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Аккаунт нужен для резервной копии в облаке и переноса '
              'данных на новое устройство.',
              style: theme.textTheme.bodySmall!.copyWith(
                color: c.badgeNewText,
                fontSize: 12.5,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Постоянный блок ожидания подтверждения email после регистрации.
class _PendingEmailCard extends StatelessWidget {
  const _PendingEmailCard({
    required this.email,
    required this.resending,
    required this.onResend,
    required this.onGoToLogin,
  });

  final String email;
  final bool resending;
  final VoidCallback onResend;
  final VoidCallback onGoToLogin;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    return Container(
      decoration: cardDecoration(context: context),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: c.badgeNewBg,
                  borderRadius: BorderRadius.circular(kRadiusCard),
                ),
                child: Icon(
                  LucideIcons.mailCheck,
                  size: 24,
                  color: c.badgeNewText,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  'Подтвердите email',
                  style: theme.textTheme.titleLarge,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            'Мы отправили письмо на $email. Перейдите по ссылке из письма, '
            'затем вернитесь в приложение и войдите.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 8),
          Text(
            'Если адрес новый — проверьте почту. '
            'Если вы уже регистрировались — войдите.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: resending ? null : onResend,
            child: resending
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: c.onAccent,
                    ),
                  )
                : const Text('Отправить письмо ещё раз'),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: resending ? null : onGoToLogin,
            child: const Text('Перейти ко входу'),
          ),
        ],
      ),
    );
  }
}

/// Шапка экрана: логотип и название приложения.
class _AuthHeader extends StatelessWidget {
  const _AuthHeader();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        const AppLogo(size: 64),
        const SizedBox(height: 12),
        Text('BanquetOS', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 4),
        Text(
          'Войдите в аккаунт или зарегистрируйтесь',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}

/// Строка переключателя «Запомнить меня» с зоной нажатия по всей ширине.
class _RememberMeRow extends StatelessWidget {
  const _RememberMeRow({
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final bool value;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    return Material(
      color: c.card,
      borderRadius: BorderRadius.circular(kRadiusButton),
      child: InkWell(
        onTap: enabled ? () => onChanged(!value) : null,
        borderRadius: BorderRadius.circular(kRadiusButton),
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(kRadiusButton),
            border: Border.all(color: c.cardBorder),
          ),
          child: Row(
            children: [
              Checkbox(
                value: value,
                activeColor: c.accent,
                onChanged: enabled ? (v) => onChanged(v ?? false) : null,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Запомнить меня',
                  style: theme.textTheme.bodyMedium!.copyWith(
                    color: enabled ? c.textPrimary : c.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Кнопка-сегмент переключателя (активная — изумрудная).
class _SegmentButton extends StatelessWidget {
  const _SegmentButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    return Material(
      color: selected ? c.accent : c.card,
      borderRadius: BorderRadius.circular(kRadiusButton),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(kRadiusButton),
        child: Container(
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(kRadiusButton),
            border: Border.all(
              color: selected ? c.accent : c.cardBorder,
            ),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelMedium!.copyWith(
              color: selected ? c.onAccent : c.textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

/// Подсказка об офлайн-режиме.
class _OfflineHint extends StatelessWidget {
  const _OfflineHint();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.badgeNewBg,
        borderRadius: BorderRadius.circular(kRadiusCard),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            LucideIcons.wifiOff,
            size: 16,
            color: c.badgeNewText,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'После входа приложение работает без интернета.',
              style: theme.textTheme.bodySmall!.copyWith(
                color: c.badgeNewText,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
