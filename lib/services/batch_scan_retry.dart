import 'dart:async';

import 'gemini_service.dart';

/// Максимум автоматических повторов одного файла при временном сбое.
const int kBatchScanRetries = 2;
const Duration _retryDelay = Duration(milliseconds: 800);

/// Выполняет распознавание файла, автоматически повторяя его только при
/// временных сбоях (таймаут, сеть, 429/5xx). Ошибки разбора и пустой результат
/// не повторяются — пользователю нужно предложить другое фото.
Future<T> scanFileWithRetry<T>(
  Future<T> Function() action, {
  bool Function()? isCancelled,
  int maxRetries = kBatchScanRetries,
}) async {
  for (var attempt = 0; ; attempt++) {
    try {
      return await action();
    } on GeminiException catch (e) {
      if (!e.transient || attempt >= maxRetries) rethrow;
      if (isCancelled?.call() ?? false) rethrow;
      await Future<void>.delayed(_retryDelay * (attempt + 1));
      if (isCancelled?.call() ?? false) rethrow;
    }
  }
}
