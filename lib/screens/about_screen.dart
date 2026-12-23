import 'package:flutter/services.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../theme/app_theme.dart';
import '../utils/app_links.dart';
import '../widgets/banquet_pattern_background.dart';

/// Версия приложения из --dart-define APP_VERSION (fallback для dev-сборок).
const String kAppVersion =
    String.fromEnvironment('APP_VERSION', defaultValue: '1.0.6');

/// Номер сборки из --dart-define APP_BUILD_NUMBER (fallback для dev-сборок).
const String kAppBuildNumber =
    String.fromEnvironment('APP_BUILD_NUMBER', defaultValue: '6');

/// Экран «О приложении»: версия, правовые ссылки и контакт поддержки.
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  String get _version => kAppVersion.trim().isEmpty ? 'dev' : kAppVersion.trim();

  String get _buildNumber =>
      kAppBuildNumber.trim().isEmpty ? 'dev' : kAppBuildNumber.trim();

  Future<void> _copy(
    BuildContext context,
    String value,
    String message,
  ) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _share(
    BuildContext context, {
    required String text,
    required String subject,
  }) async {
    try {
      await SharePlus.instance.share(ShareParams(text: text, subject: subject));
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось поделиться')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return BanquetPatternBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: const Text('О приложении')),
        body: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                decoration: cardDecoration(),
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        color: AppColors.accent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: const Icon(
                        LucideIcons.info,
                        size: 28,
                        color: AppColors.accent,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      AppLinks.appName,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Версия $_version (сборка $_buildNumber)',
                      textAlign: TextAlign.center,
                      style: AppTheme.number(theme.textTheme.bodyMedium!.copyWith(
                        color: AppColors.textSecondary,
                      )),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              _AboutCard(
                title: 'Документы',
                children: [
                  _LinkBlock(
                    label: AppLinks.privacyPolicyLabel,
                    value: AppLinks.privacyPolicyUrl,
                    onCopy: () => _copy(
                      context,
                      AppLinks.privacyPolicyUrl,
                      'Ссылка на политику скопирована',
                    ),
                    onShare: () => _share(
                      context,
                      text: AppLinks.privacyPolicyUrl,
                      subject: AppLinks.privacyPolicyLabel,
                    ),
                  ),
                  const Divider(height: 24),
                  _LinkBlock(
                    label: AppLinks.termsOfUseLabel,
                    value: AppLinks.termsOfUseUrl,
                    onCopy: () => _copy(
                      context,
                      AppLinks.termsOfUseUrl,
                      'Ссылка на условия скопирована',
                    ),
                    onShare: () => _share(
                      context,
                      text: AppLinks.termsOfUseUrl,
                      subject: AppLinks.termsOfUseLabel,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Скопируйте ссылку и откройте её в браузере.',
                    style: theme.textTheme.bodySmall!.copyWith(fontSize: 12.5),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              _AboutCard(
                title: 'Поддержка',
                children: [
                  _LinkBlock(
                    label: 'Email поддержки',
                    value: AppLinks.supportEmail,
                    onCopy: () => _copy(
                      context,
                      AppLinks.supportEmail,
                      'Email поддержки скопирован',
                    ),
                    onShare: () => _share(
                      context,
                      text: AppLinks.supportEmail,
                      subject: 'Поддержка ${AppLinks.appName}',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Компактный переход «О приложении» для экрана настроек.
class AboutAppTile extends StatelessWidget {
  const AboutAppTile({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: cardDecoration(),
      child: Material(
        type: MaterialType.transparency,
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 16),
          leading: const Icon(LucideIcons.info, color: AppColors.accent),
          title: Text(
            'О приложении',
            style: theme.textTheme.bodyMedium!.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          subtitle: Text(
            'Версия, документы и поддержка',
            style: theme.textTheme.bodySmall!.copyWith(fontSize: 12.5),
          ),
          trailing: const Icon(LucideIcons.chevronRight, size: 18),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const AboutScreen()),
          ),
        ),
      ),
    );
  }
}

class _AboutCard extends StatelessWidget {
  const _AboutCard({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: cardDecoration(),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: theme.textTheme.titleSmall!.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          ...children,
        ],
      ),
    );
  }
}

class _LinkBlock extends StatelessWidget {
  const _LinkBlock({
    required this.label,
    required this.value,
    required this.onCopy,
    required this.onShare,
  });

  final String label;
  final String value;
  final VoidCallback onCopy;
  final VoidCallback onShare;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          style: theme.textTheme.bodyMedium!.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        SelectableText(
          value,
          style: theme.textTheme.bodySmall!.copyWith(
            fontSize: 12.5,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: onCopy,
              icon: const Icon(LucideIcons.copy, size: 16),
              label: const Text('Скопировать'),
            ),
            OutlinedButton.icon(
              onPressed: onShare,
              icon: const Icon(LucideIcons.share2, size: 16),
              label: const Text('Поделиться'),
            ),
          ],
        ),
      ],
    );
  }
}
