import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Повторы HTTP-запросов при временных сбоях.
///
/// Повторяем только при статусах 429, 500, 502, 503, 504 и сетевых
/// тайм-аутах. Ошибки клиента (400, 401, 403, 404 и т.п.) не повторяются.
/// Максимум 3 повтора (4 попытки всего), пауза 1 -> 2 -> 4 с + jitter.
class HttpRetry {
  HttpRetry._();

  static const Set<int> retryStatuses = {429, 500, 502, 503, 504};
  static const int maxRetries = 3;
  static const int _baseDelayMs = 1000;
  static const int _maxJitterMs = 300;
  static final Random _random = Random();

  /// Выполняет [request] с повторами. [label] используется в логах.
  ///
  /// [retryReason] позволяет считать временным сбоем ответ с обычным
  /// статусом (например, 200 с обрезанным/невалидным JSON): если функция
  /// вернула непустую причину — запрос повторяется по тем же правилам.
  static Future<http.Response> send(
    Future<http.Response> Function() request, {
    String? label,
    String? Function(http.Response response)? retryReason,
    int retries = maxRetries,
  }) async {
    final tag = label == null ? '[HttpRetry]' : '[HttpRetry][$label]';
    for (var attempt = 0; ; attempt++) {
      final attemptNo = attempt + 1;
      try {
        final response = await request();
        final reason = retryStatuses.contains(response.statusCode)
            ? 'HTTP ${response.statusCode}'
            : retryReason?.call(response);
        final retryable = reason != null;
        if (!retryable || attempt >= retries) {
          if (retryable) {
            debugPrint(
              '$tag попытка $attemptNo: $reason, '
              'повторы исчерпаны ($retries)',
            );
          }
          return response;
        }
        debugPrint(
          '$tag попытка $attemptNo: $reason, '
          'повтор ${attempt + 1}/$retries',
        );
      } on TimeoutException catch (e) {
        if (attempt >= retries) {
          debugPrint(
            '$tag попытка $attemptNo: тайм-аут (${e.message ?? 'timeout'}), '
            'повторы исчерпаны ($retries)',
          );
          rethrow;
        }
        debugPrint(
          '$tag попытка $attemptNo: тайм-аут (${e.message ?? 'timeout'}), '
          'повтор ${attempt + 1}/$retries',
        );
      }

      final delayMs =
          _baseDelayMs * (1 << attempt) + _random.nextInt(_maxJitterMs);
      debugPrint('$tag пауза $delayMs мс перед повтором ${attempt + 1}');
      await Future<void>.delayed(Duration(milliseconds: delayMs));
    }
  }
}
