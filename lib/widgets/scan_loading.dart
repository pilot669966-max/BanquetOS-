import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// Индикатор процесса ИИ-распознавания (общий для сканеров и импорта).
class ScanLoading extends StatelessWidget {
  const ScanLoading({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(color: AppColors.accent),
          const SizedBox(height: 16),
          Text(text, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            'Обычно занимает 10–30 секунд',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}