import 'dart:async';
import 'dart:io' show HttpDate;
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Повторы HTTP-запросов при временных сбоях.
///
/// По умолчанию повторы выключены (POST и другие неидемпотентные запросы
/// не должны повторяться без явной пометки). Чтобы разрешить повторы,
/// вызывающий передаёт `retryable: true` (идемпотентные GET и т.п.).
///
/// Повторяем только при статусах 408, 429, 500, 502, 503, 504 и сетевых
/// тайм-аутах. Ошибки клиента (400, 401, 403, 404 и т.п.) не повторяются.
/// Максимум 3 повтора (4 попытки всего), пауза 1 -> 2 -> 4 с + jitter;
/// заголовок `Retry-After` (секунды или HTTP-date) учитывается,
/// итоговая задержка ограничена сверху [maxDelayMs].
class HttpRetry {
  HttpRetry._();

  static const Set<int> retryStatuses = {408, 429, 500, 502, 503, 504};
  static const int maxRetries = 3;
  static const int _baseDelayMs = 1000;
  static const int _maxJitterMs = 300;
  static const int maxDelayMs = 30000;
  static final Random _random = Random();

  /// Выполняет [request] с повторами. [label] используется в логах.
  ///
  /// [retryReason] позволяет считать временным сбоем ответ с обычным
  /// статусом (например, 200 с обрезанным/невалидным JSON): если функция
  /// вернула непустую причину — запрос повторяется по тем же правилам.
  ///
  /// [retryable] — явное разрешение повторов. По умолчанию `false`:
  /// POST и прочие неидемпотентные запросы не повторяются.
  static Future<http.Response> send(
    Future<http.Response> Function() request, {
    String? label,
    String? Function(http.Response response)? retryReason,
    int retries = maxRetries,
    bool retryable = false,
  }) async {
    final tag = label == null ? '[HttpRetry]' : '[HttpRetry][$label]';
    for (var attempt = 0; ; attempt++) {
      final attemptNo = attempt + 1;
      Duration delay;
      try {
        final response = await request();
        final reason = retryStatuses.contains(response.statusCode)
            ? 'HTTP ${response.statusCode}'
            : retryReason?.call(response);
        if (reason == null) return response;
        if (!retryable) {
          debugPrint(
            '$tag попытка $attemptNo: $reason, '
            'повтор отключён (неидемпотентный запрос)',
          );
          return response;
        }
        if (attempt >= retries) {
          debugPrint(
            '$tag попытка $attemptNo: $reason, '
            'повторы исчерпаны ($retries)',
          );
          return response;
        }
        delay = _retryDelay(attempt, response.headers['retry-after']);
        debugPrint(
          '$tag попытка $attemptNo: $reason, '
          'повтор ${attempt + 1}/$retries через ${delay.inMilliseconds} мс',
        );
      } on TimeoutException catch (e) {
        if (!retryable || attempt >= retries) {
          debugPrint(
            '$tag попытка $attemptNo: тайм-аут (${e.message ?? 'timeout'}), '
            'повторы ${retryable ? 'исчерпаны ($retries)' : 'отключены'}',
          );
          rethrow;
        }
        delay = _retryDelay(attempt, null);
        debugPrint(
          '$tag попытка $attemptNo: тайм-аут (${e.message ?? 'timeout'}), '
          'повтор ${attempt + 1}/$retries через ${delay.inMilliseconds} мс',
        );
      }

      await Future<void>.delayed(delay);
    }
  }

  /// Задержка перед повтором: экспоненциальный backoff + jitter,
  /// не меньше `Retry-After` (если он больше) и не больше [maxDelayMs].
  static Duration _retryDelay(int attempt, String? retryAfterHeader) {
    final baseMs = _baseDelayMs * (1 << attempt) + _random.nextInt(_maxJitterMs);
    final retryAfterMs = _parseRetryAfter(retryAfterHeader);
    final targetMs = (retryAfterMs != null && retryAfterMs > baseMs)
        ? retryAfterMs
        : baseMs;
    final cappedMs = targetMs < 0
        ? 0
        : (targetMs > maxDelayMs ? maxDelayMs : targetMs);
    return Duration(milliseconds: cappedMs);
  }

  /// Разбирает `Retry-After` в миллисекундах: целые секунды или HTTP-date.
  static int? _parseRetryAfter(String? header) {
    if (header == null) return null;
    final raw = header.trim();
    if (raw.isEmpty) return null;
    final seconds = int.tryParse(raw);
    if (seconds != null) {
      if (seconds <= 0) return 0;
      // Защита от переполнения при умножении.
      return seconds > maxDelayMs ~/ 1000 ? maxDelayMs : seconds * 1000;
    }
    try {
      final date = HttpDate.parse(raw);
      final diffMs = date.difference(DateTime.now().toUtc()).inMilliseconds;
      return diffMs <= 0 ? 0 : diffMs;
    } catch (_) {
      return null;
    }
  }
}
