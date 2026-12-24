import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../models/scan_results.dart';
import '../../services/gemini_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/image_pick.dart';

/// Скан этикетки КБЖУ: выбор фото -> Gemini -> результат (или null при ошибке).
Future<KbjuResult?> scanLabelFlow(BuildContext context) async {
  final source = await showScanSourceSheet(context, title: 'Фото этикетки (КБЖУ)');
  if (source == null || !context.mounted) return null;
  final image = await pickScanImage(context, source);
  if (image == null || !context.mounted) return null;
  return _withLoading(
    context,
    'Распознавание этикетки…',
    () => GeminiService.instance.scanLabel(image),
    notFoundMessage: 'На фото не найдено значений КБЖУ. Попробуйте другое фото.',
  );
}

/// Поиск КБЖУ в интернете по названию продукта через Gemini.
Future<KbjuResult?> findKbjuFlow(BuildContext context, String productName) {
  return _withLoading(
    context,
    'Поиск КБЖУ: $productName',
    () => GeminiService.instance.findKbju(productName),
    notFoundMessage: 'КБЖУ для «$productName» не найдено. Заполните вручную.',
  );
}

/// Выполняет запрос с модальным индикатором; ошибки показывает в snackbar.
Future<KbjuResult?> _withLoading(
  BuildContext context,
  String text,
  Future<KbjuResult> Function() action, {
  required String notFoundMessage,
}) async {
  final navigator = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final c = AppThemeColors.of(context);
  var dialogOpen = true;
  unawaited(showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => AlertDialog(
      content: Row(
        children: [
          SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2.5, color: c.accent),
          ),
          const SizedBox(width: 16),
          Expanded(child: Text(text)),
        ],
      ),
    ),
  ).whenComplete(() => dialogOpen = false));
  try {
    final result = await action();
    // Диалог мог быть закрыт кнопкой «Назад» — не закрываем лишний экран.
    if (dialogOpen) navigator.pop();
    if (result.isEmpty) {
      if (context.mounted) {
        messenger.showSnackBar(SnackBar(content: Text(notFoundMessage)));
      }
      return null;
    }
    return result;
  } on GeminiException catch (e) {
    if (dialogOpen) navigator.pop();
    if (context.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
    return null;
  } catch (_) {
    if (dialogOpen) navigator.pop();
    if (context.mounted) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Не удалось выполнить запрос. Повторите позже.')),
      );
    }
    return null;
  }
}