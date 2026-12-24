import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// Индикатор процесса ИИ-распознавания (общий для сканеров и импорта).
/// Во время повторов запроса спиннер продолжает вращаться; при задержке
/// показывается нейтральный статус «Уточняем данные…».
class ScanLoading extends StatefulWidget {
  const ScanLoading({super.key, required this.text, this.onCancel});

  final String text;
  final VoidCallback? onCancel;

  @override
  State<ScanLoading> createState() => _ScanLoadingState();
}

class _ScanLoadingState extends State<ScanLoading> {
  static const _slowDelay = Duration(seconds: 12);

  Timer? _timer;
  bool _slow = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(_slowDelay, () {
      if (mounted) setState(() => _slow = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(color: c.accent),
          const SizedBox(height: 16),
          Text(widget.text, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            _slow ? 'Уточняем данные…' : 'Обычно занимает 10–30 секунд',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (widget.onCancel != null) ...[
            const SizedBox(height: 8),
            TextButton(
              onPressed: widget.onCancel,
              child: const Text('Отменить'),
            ),
          ],
        ],
      ),
    );
  }
}
