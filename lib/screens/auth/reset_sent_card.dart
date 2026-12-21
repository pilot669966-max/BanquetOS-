import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';

/// Постоянная карточка после отправки письма для сброса пароля.
class ResetSentCard extends StatelessWidget {
  const ResetSentCard({
    super.key,
    required this.email,
    required this.onBack,
  });

  final String email;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: cardDecoration(),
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
                  color: AppColors.badgeNewBg,
                  borderRadius: BorderRadius.circular(kRadiusCard),
                ),
                child: const Icon(
                  LucideIcons.mail,
                  size: 24,
                  color: AppColors.badgeNewText,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  'Проверьте почту',
                  style: theme.textTheme.titleLarge,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            'Если этот email зарегистрирован, мы отправили на $email письмо '
            'со ссылкой для сброса пароля. Перейдите по ссылке из письма, '
            'придумайте новый пароль и вернитесь в приложение.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),
          TextButton(
            onPressed: onBack,
            child: const Text('Вернуться ко входу'),
          ),
        ],
      ),
    );
  }
}
