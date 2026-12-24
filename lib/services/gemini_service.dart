import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../data/database_service.dart';
import '../models/app_settings.dart';
import '../models/order_import_draft.dart';
import '../models/scan_results.dart';
import '../utils/text_encoding.dart';
import 'auth_service.dart';
import 'http_retry.dart';
import 'keys_service.dart';

/// Ошибка ИИ-распознавания с сообщением для пользователя.
class GeminiException implements Exception {
  GeminiException(this.message, {this.transient = false});
  final String message;

  /// Временный сбой (таймаут, сеть, лимит 429 или 5xx): запрос можно повторить.
  final bool transient;

  @override
  String toString() => message;
}

/// Индексы колонок табличного прайса, определённые ИИ по первым строкам.
class TableColumns {
  const TableColumns({
    this.name,
    this.unit,
    this.price,
    this.quantity,
    this.weight,
    this.headerRows = 0,
    this.weightUnit,
  });

  final int? name;
  final int? unit;
  final int? price;
  final int? quantity;
  final int? weight;
  final int headerRows;

  /// Единица колонки веса: 'g', 'kg' или null.
  final String? weightUnit;

  factory TableColumns.fromJson(Map<String, dynamic> json) {
    int? index(dynamic value) {
      if (value is num) return value.toInt();
      if (value is String) return int.tryParse(value.trim());
      return null;
    }

    final rows = index(json['headerRows']);
    final hasHeader = json['hasHeader'] == true;
    final rawUnit = (json['weightUnit']?.toString() ?? '').trim().toLowerCase();
    String? weightUnit;
    if (rawUnit.contains('кг') || rawUnit == 'kg') {
      weightUnit = 'kg';
    } else if (rawUnit.contains('г') || rawUnit == 'g') {
      weightUnit = 'g';
    }
    return TableColumns(
      name: index(json['name']),
      unit: index(json['unit']),
      price: index(json['price']),
      quantity: index(json['quantity']),
      weight: index(json['weight']),
      headerRows: rows != null && rows >= 0 ? rows : (hasHeader ? 1 : 0),
      weightUnit: weightUnit,
    );
  }
}

/// Клиент защищённого Cloudflare Worker `banquetos` (мультимодальные запросы
/// фото/текст/PDF, Этап 5). Воркер сам подставляет серверный ключ Gemini,
/// клиент передаёт только Supabase JWT в заголовке Authorization.
class GeminiService {
  GeminiService._();

  static final GeminiService instance = GeminiService._();

  /// Единый базовый URL воркера (из KeysService, без завершающего `/`).
  String get _workerBase => KeysService.instance.workerBaseUrl;
  /// Legacy-маршрут списка моделей Gemini.
  String get _proxyBase => '$_workerBase/v1beta/models';
  /// Legacy-маршрут LLM-нормализации ингредиентов на Cloudflare Worker.
  /// Воркер сам выполняет нормализацию (system prompt + Structured Outputs)
  /// и возвращает строгий JSON по контракту NormalizationResult.
  String get _normalizeBase => '$_workerBase/v1beta/normalize-ingredients';
  /// Единый генеративный маршрут воркера (проксирует Gemini).
  String get _generateBase => '$_workerBase/ai/generate';
  static const _fallbackModels = [
    'gemini-3.5-flash-lite',
    'gemini-3-flash-lite',
    'gemini-3-flash',
  ];
  /// Таймаут для фото и лёгких текстовых запросов.
  static const _timeout = Duration(seconds: 25);
  /// Таймаут для тяжёлых PDF/документов.
  static const _documentTimeout = Duration(seconds: 45);
  static const _modelsTimeout = Duration(seconds: 25);
  static const _maxInlineBytes = 15 * 1024 * 1024;
  /// Максимальная длина текста TXT-рецепта, отправляемого в Gemini.
  static const _maxRecipeTextChars = 60000;

  /// Закэшированный упорядоченный список подходящих flash-моделей
  /// (без префикса `models/`). Первая — приоритетная.
  static List<String>? _cachedModels;

  /// Возвращает заголовок Authorization для запросов к Cloudflare Worker.
  /// Без активной сессии запрос не отправляется — сразу понятная ошибка для UI.
  Future<String> _authorizationHeader() async {
    final auth = AuthService.instance;
    if (auth.accessToken == null) {
      throw GeminiException('Для работы ИИ-функций необходимо войти в аккаунт');
    }
    final refreshed = await auth.ensureFreshAccessToken();
    if (!refreshed) {
      if (auth.accessToken == null) {
        throw GeminiException('Для работы ИИ-функций необходимо войти в аккаунт');
      }
      throw GeminiException(
        'Не удалось продлить сессию (нет сети или сессия истекла). '
        'Проверьте подключение и попробуйте снова.',
      );
    }
    final token = auth.accessToken;
    if (token == null || token.isEmpty) {
      throw GeminiException('Для работы ИИ-функций необходимо войти в аккаунт');
    }
    return 'Bearer $token';
  }

  /// Обёртка над HttpRetry с единой классификацией сетевых сбоев:
  /// TimeoutException/SocketException и прочие ошибки соединения
  /// превращаются в transient GeminiException с понятным текстом.
  Future<http.Response> _retrySend(
    Future<http.Response> Function() request, {
    String? label,
    String? Function(http.Response response)? retryReason,
    bool retryable = false,
  }) async {
    // HTTP 408 считаем transient локально, не полагаясь на список статусов
    // в HttpRetry (ветка http_retry.dart может не содержать 408).
    String? effectiveRetryReason(http.Response response) {
      if (response.statusCode == 408) return 'HTTP 408';
      return retryReason?.call(response);
    }

    try {
      return await HttpRetry.send(
        request,
        label: label,
        retryReason: effectiveRetryReason,
        retryable: retryable,
      );
    } on GeminiException {
      rethrow;
    } on TimeoutException {
      throw GeminiException(
        'Превышено время ожидания, попробуйте ещё раз',
        transient: true,
      );
    } on SocketException {
      throw GeminiException('Нет подключения к интернету.', transient: true);
    } catch (e) {
      debugPrint('Gemini request failed: ${e.runtimeType}: $e');
      throw GeminiException(
        'Не удалось связаться с Gemini API (таймаут или сеть).',
        transient: true,
      );
    }
  }

  /// Выполняет запрос с актуальным токеном. При 401 один раз выполняет
  /// принудительный refresh и повторяет исходный запрос; при неудаче
  /// возвращает ответ 401 без бесконечного цикла.
  Future<http.Response> _authorizedSend(
    Future<http.Response> Function(String authHeader) request, {
    String? label,
    String? Function(http.Response response)? retryReason,
    bool retryable = false,
  }) async {
    final auth = AuthService.instance;
    final authHeader = await _authorizationHeader();
    final response = await _retrySend(
      () => request(authHeader),
      label: label,
      retryReason: retryReason,
      retryable: retryable,
    );
    if (response.statusCode != 401) return response;

    // Токен мог протухнуть между проверкой и запросом — один force-refresh.
    final refreshed = await auth.ensureTokenStatus(force: true);
    if (refreshed == TokenRefreshStatus.networkError) {
      throw GeminiException(
        'Не удалось обновить сессию: нет подключения к интернету. Повторите позже.',
      );
    }
    final token = auth.accessToken;
    if (refreshed != TokenRefreshStatus.fresh ||
        token == null ||
        token.isEmpty) {
      return response;
    }
    return _retrySend(
      () => request('Bearer $token'),
      label: label == null ? 'retry 401' : '$label (retry 401)',
      retryReason: retryReason,
      retryable: retryable,
    );
  }

  /// Получает список моделей с поддержкой generateContent и `flash` в названии.
  /// Исключает pro/ultra/exp/preview, служебные и устаревшие модели 2.0/2.5;
  /// в приоритете `gemini-3.5-flash-lite`, затем актуальные flash-модели
  /// линеек gemini-3 / gemini-4 (новее — раньше).
  Future<List<String>> _resolveModels() async {
    if (_cachedModels != null) return _cachedModels!;

    const excluded = [
      'tts', 'image', 'audio', 'embedding', 'pro', 'ultra', 'exp', 'preview',
      '2.0', '2.5',
    ];
    final found = <String>[];
    try {
      final uri = Uri.parse(_proxyBase);
      final response = await _authorizedSend(
        (authHeader) => http.get(
          uri,
          headers: {'Authorization': authHeader},
        ).timeout(_modelsTimeout),
        label: 'Gemini models',
        retryable: true,
      );
      if (response.statusCode == 200) {
        final body = _toMap(jsonDecode(utf8.decode(response.bodyBytes)));
        final models = _toList(body?['models']);
        for (final item in models) {
          final map = _toMap(item);
          if (map == null) continue;
          final rawName = _stringOf(map['name']);
          final shortName = rawName.startsWith('models/') ? rawName.substring(7) : rawName;
          final lower = shortName.toLowerCase();
          final methods = _toList(map['supportedGenerationMethods']);
          final canGenerate = methods.any((m) => m is String && m == 'generateContent');
          if (!canGenerate) continue;
          if (!lower.contains('flash')) continue;
          if (excluded.any(lower.contains)) continue;
          if (!found.contains(shortName)) found.add(shortName);
        }
      }
    } catch (_) {
      // Список моделей не получен — используем fallback.
      debugPrint(
        'Gemini models: список недоступен, fallback=${_fallbackModels.join(', ')}',
      );
    }

    // Приоритет: gemini-3.5-flash-lite, затем актуальные flash-модели
    // линеек gemini-3 / gemini-4, затем остальные (новее — раньше).
    final ordered = <String>[];
    for (final preferred in _fallbackModels) {
      if (found.contains(preferred)) ordered.add(preferred);
    }
    bool isActualFlash(String m) {
      final lower = m.toLowerCase();
      return (lower.startsWith('gemini-3') || lower.startsWith('gemini-4')) &&
          lower.contains('flash');
    }
    final actual = found
        .where((m) => !ordered.contains(m) && isActualFlash(m))
        .toList()
      ..sort((a, b) => b.compareTo(a));
    ordered.addAll(actual);
    final rest = found.where((m) => !ordered.contains(m)).toList()
      ..sort((a, b) => b.compareTo(a));
    ordered.addAll(rest);
    for (final fallback in _fallbackModels) {
      if (!ordered.contains(fallback)) ordered.add(fallback);
    }
    debugPrint(
      'Gemini models: найдено=${found.length}, '
      'используем=${ordered.take(5).join(', ')}'
      '${ordered.length > 5 ? ', …' : ''}',
    );
    _cachedModels = ordered;
    return ordered;
  }

  // ---------- Публичные методы распознавания ----------

  /// Чек/накладная (фото) -> список позиций с ценами BYN.
  Future<List<ScannedItem>> scanReceipt(File image) async {
    final text = await _ask(
      parts: [
        await _imagePart(image),
        _textPart(_itemsPrompt(
          'Распознай бумажный чек или накладную на фото. '
          'Извлеки все товарные позиции с количеством и ценами.',
        )),
      ],
      responseSchema: _itemsSchema,
    );
    return _parseItems(text);
  }

  /// Прайс/накладная из файла (PDF) -> список позиций с ценами BYN.
  Future<List<ScannedItem>> parsePricePdf(Uint8List bytes) async {
    if (bytes.length > _maxInlineBytes) {
      throw GeminiException('PDF слишком большой (более 15 МБ). Уменьшите файл.');
    }
    final text = await _ask(
      parts: [
        {
          'inline_data': {'mime_type': 'application/pdf', 'data': base64Encode(bytes)},
        },
        _textPart(_itemsPrompt(
          'Извлеки из PDF-документа (прайс, накладная, спецификация) '
          'все товарные позиции с ценами.',
        )),
      ],
      responseSchema: _itemsSchema,
      timeout: _documentTimeout,
    );
    return _parseItems(text);
  }

  /// Прайс/накладная из бинарного Excel (.xls) -> список позиций с ценами BYN.
  /// Байты отправляются в Gemini как есть, без декодирования как текста.
  Future<List<ScannedItem>> parsePriceXls(Uint8List bytes) async {
    if (bytes.length > _maxInlineBytes) {
      throw GeminiException('Файл Excel слишком большой (более 15 МБ). Уменьшите файл.');
    }
    final text = await _ask(
      parts: [
        {
          'inline_data': {
            'mime_type': 'application/vnd.ms-excel',
            'data': base64Encode(bytes),
          },
        },
        _textPart(_itemsPrompt(
          'Извлеки из Excel-файла (.xls: прайс, накладная, спецификация) '
          'все товарные позиции: наименование товара, фасовку/единицу измерения '
          'и цену в BYN.',
        )),
      ],
      responseSchema: _itemsSchema,
      timeout: _documentTimeout,
    );
    return _parseItems(text);
  }

  /// Неструктурированный текст прайса (TXT/CSV/таблица) -> позиции.
  Future<List<ScannedItem>> parsePriceText(String content) async {
    final text = await _ask(
      parts: [
        _textPart(_itemsPrompt(
          'Извлеки из текста прайса/накладной все товарные позиции с ценами. '
          'Текст документа:\n"""\n$content\n"""',
        )),
      ],
      responseSchema: _itemsSchema,
      timeout: _documentTimeout,
    );
    return _parseItems(text);
  }

  /// Заказ из текста (сообщение, таблица TSV, список блюд) -> черновик импорта.
  Future<OrderImportDraft> parseOrderText(String text) async {
    final content = text.trim();
    if (content.isEmpty) {
      throw GeminiException('Введите текст заказа.');
    }
    final response = await _ask(
      parts: [
        _textPart(_orderPrompt(
          'Извлеки заказ из текста. Текст заказа:\n"""\n$content\n"""',
        )),
      ],
      label: 'Заказ из текста',
      responseSchema: _orderSchema,
      timeout: _documentTimeout,
    );
    return _parseOrderDraft(response, OrderImportSource.text);
  }

  /// Заказ с фото (рукопись, скриншот, макет) -> черновик импорта.
  Future<OrderImportDraft> parseOrderImage(File image) async {
    final response = await _ask(
      parts: [
        await _imagePart(image),
        _textPart(_orderPrompt(
          'Распознай заказ на фото (рукописный текст, скриншот, сообщение или макет).',
        )),
      ],
      label: 'Заказ с фото',
      responseSchema: _orderSchema,
    );
    return _parseOrderDraft(response, OrderImportSource.photo);
  }

  /// Заказ из бинарного Excel (.xls) -> черновик импорта.
  /// Байты отправляются в Gemini как есть, без декодирования как текста.
  Future<OrderImportDraft> parseOrderXls(Uint8List bytes) async {
    if (bytes.isEmpty) {
      throw GeminiException('Файл Excel пустой.');
    }
    if (bytes.length > _maxInlineBytes) {
      throw GeminiException('Файл Excel слишком большой (более 15 МБ). Уменьшите файл.');
    }
    final response = await _ask(
      parts: [
        {
          'inline_data': {
            'mime_type': 'application/vnd.ms-excel',
            'data': base64Encode(bytes),
          },
        },
        _textPart(_orderPrompt(
          'Извлеки заказ из Excel-файла (.xls): заказчик, количество гостей, '
          'дата, комментарий и список блюд с порциями, ценами и выходом, если указаны.',
        )),
      ],
      label: 'Заказ из Excel',
      responseSchema: _orderSchema,
      timeout: _documentTimeout,
    );
    return _parseOrderDraft(response, OrderImportSource.excel);
  }

  /// Заказ из PDF-документа -> черновик импорта.
  /// Байты отправляются в Gemini как есть (inline_data application/pdf).
  Future<OrderImportDraft> parseOrderPdf(Uint8List bytes) async {
    if (bytes.isEmpty) {
      throw GeminiException('Файл PDF пустой.');
    }
    if (bytes.length > _maxInlineBytes) {
      throw GeminiException('Файл PDF слишком большой (более 15 МБ). Уменьшите файл.');
    }
    final response = await _ask(
      parts: [
        {
          'inline_data': {
            'mime_type': 'application/pdf',
            'data': base64Encode(bytes),
          },
        },
        _textPart(_orderPrompt(
          'Извлеки заказ из PDF-документа (заказ, спецификация, накладная или скан): '
          'заказчик, количество гостей, дата, комментарий и список блюд с порциями, '
          'ценами и выходом, если указаны.',
        )),
      ],
      label: 'Заказ из PDF',
      responseSchema: _orderSchema,
      timeout: _documentTimeout,
    );
    return _parseOrderDraft(response, OrderImportSource.pdf);
  }

  /// Массовая рассортировка продуктов: [namesById] — id продукта -> название.
  /// Возвращает id -> категория из актуального списка [categories]
  /// (по умолчанию — AppSettings.productCategories из локальной базы).
  Future<Map<String, String>> categorizeProducts(
    Map<String, String> namesById, {
    List<String>? categories,
  }) async {
    if (namesById.isEmpty) return {};
    final available = _productCategories(categories);
    final buffer = StringBuffer();
    namesById.forEach((id, name) {
      buffer.writeln('- id: $id | товар: $name');
    });
    final text = await _ask(
      parts: [
        _textPart(
          'Ты товаровед профессиональной кухни. Для каждого товара выбери '
          'наиболее подходящую категорию СТРОГО из списка: ${available.join(', ')}.\n'
          'Правила: не придумывай новые категории; если товар не подходит '
          'ни под одну категорию, выбери «Прочее» (если она есть в списке); '
          'название категории должно совпадать со списком дословно.\n'
          'Верни СТРОГО JSON без пояснений:\n'
          '{"items":[{"id":"id_товара","category":"название_категории"}]}\n'
          'Товары:\n$buffer',
        ),
      ],
      label: 'Категории продуктов',
      responseSchema: _categoriesSchema,
      timeout: _documentTimeout,
    );
    final json = _decodeJson(text);
    final rawItems = json['items'];
    if (rawItems != null && rawItems is! List) {
      throw GeminiException('Не удалось разобрать ответ ИИ. Попробуйте еще раз.');
    }
    final result = <String, String>{};
    for (final raw in _toList(rawItems)) {
      final map = _toMap(raw);
      if (map == null) continue;
      final rawId = map['id'];
      final id = rawId is String ? rawId.trim() : '';
      if (!namesById.containsKey(id)) continue;
      final rawCategory = map['category'];
      final category = _matchCategory(
        rawCategory is String ? rawCategory : rawCategory?.toString(),
        available,
      );
      if (category != null) result[id] = category;
    }
    return result;
  }

  /// Определяет индексы колонок таблицы по первым 5–10 непустым строкам.
  /// Остальные строки парсятся локально на Dart, без отправки в Gemini.
  Future<TableColumns> detectTableColumns(List<List<String>> sampleRows) async {
    final buffer = StringBuffer();
    for (var i = 0; i < sampleRows.length; i++) {
      final cells = sampleRows[i]
          .map((c) => c.replaceAll(RegExp(r'\s+'), ' ').trim())
          .toList();
      buffer.writeln('$i: ${cells.join(' | ')}');
    }
    final text = await _ask(
      parts: [
        _textPart(
          'Ниже первые непустые строки таблицы прайса (номер строки с 0, '
          'ячейки разделены " | "). Определи 0-базовые индексы колонок:\n'
          '- name — наименование товара;\n'
          '- unit — единица измерения (кг, г, л, мл, шт);\n'
          '- price — цена за единицу в BYN;\n'
          '- quantity — количество/фасовка (если есть);\n'
          '- weight — вес/масса (если есть).\n'
          'Также укажи headerRows — сколько строк заголовка сверху пропустить, '
          'и weightUnit — "g" или "kg", если колонка веса есть.\n'
          'Верни СТРОГО JSON без пояснений:\n'
          '{"name":0,"unit":1,"price":2,"quantity":null,"weight":null,'
          '"headerRows":1,"weightUnit":null}\n'
          'Если колонки нет — null. Не придумывай несуществующие индексы.\n'
          'Строки таблицы:\n$buffer',
        ),
      ],
      label: 'Колонки таблицы',
      responseSchema: _tableColumnsSchema,
      timeout: _documentTimeout,
    );
    final json = _decodeJson(text);
    try {
      return TableColumns.fromJson(json);
    } on GeminiException {
      rethrow;
    } catch (_) {
      throw GeminiException('Не удалось разобрать ответ ИИ. Попробуйте еще раз.');
    }
  }

  /// Этикетка упаковки (фото) -> КБЖУ на 100 г.
  Future<KbjuResult> scanLabel(File image) async {
    final text = await _ask(
      parts: [
        await _imagePart(image),
        _textPart(
          'Определи пищевую ценность продукта на 100 г по фото этикетки/упаковки. '
          'Если значения указаны на порцию или на 100 мл — пересчитай на 100 г. '
          '$_kbjuJsonRule Если данных на фото нет — верни нули.',
        ),
      ],
      retryReason: _kbjuRetryReason,
      responseSchema: _kbjuSchema,
      label: 'КБЖУ этикетка',
    );
    return _parseKbju(text);
  }

  /// Поиск КБЖУ по названию продукта (справочные данные через ИИ).
  Future<KbjuResult> findKbju(String productName) async {
    final text = await _ask(
      parts: [
        _textPart(
          'Найди справочные значения КБЖУ на 100 г продукта: «$productName». '
          'Это сырье для профессиональной кухни (Беларусь/Россия), '
          'используй типичные значения из справочников по пищевой ценности. '
          '$_kbjuJsonRule Если продукт неизвестен — верни нули.',
        ),
      ],
      retryReason: _kbjuRetryReason,
      responseSchema: _kbjuSchema,
      label: 'КБЖУ поиск',
    );
    return _parseKbju(text);
  }

  /// Рецепт/ТТК с фото или скриншота -> название, ингредиенты, технология.
  Future<ScannedRecipe> scanRecipe(File image) async {
    return _scanRecipeFromParts([
      await _imagePart(image),
      _textPart(_recipePrompt(
        'Распознай рецепт блюда (фото страницы, скриншот или рукописный текст).',
      )),
    ]);
  }

  /// Общая отправка частей рецепта в ИИ и разбор ответа.
  Future<ScannedRecipe> _scanRecipeFromParts(
    List<Map<String, dynamic>> parts, {
    Duration timeout = _timeout,
  }) async {
    final text = await _ask(
      parts: parts,
      responseSchema: _recipeSchema,
      label: 'Рецепт',
      timeout: timeout,
    );
    return _parseRecipe(text);
  }

  /// Рецепт из файла ([name] — имя файла, [bytes] — его содержимое).
  /// Один файл = один рецепт. Поддерживаются изображения (`jpg/jpeg/png/webp`),
  /// `pdf` и `txt`. Формат определяется по расширению, при неизвестном —
  /// по сигнатуре. Пустой файл, превышение лимита 15 МБ и неподдерживаемый
  /// формат дают понятную [GeminiException].
  Future<ScannedRecipe> scanRecipeFile({
    required String name,
    required Uint8List bytes,
  }) async {
    if (bytes.isEmpty) {
      throw GeminiException('Файл пустой.');
    }
    final kind = _recipeFileKind(name, bytes);
    switch (kind) {
      case _RecipeFileKind.image:
        if (bytes.length > _maxInlineBytes) {
          throw GeminiException('Файл слишком большой (более 15 МБ). Уменьшите файл.');
        }
        return _scanRecipeFromParts([
          {
            'inline_data': {
              'mime_type': _recipeImageMime(name, bytes),
              'data': await compute(_encodeBytes, bytes),
            },
          },
          _textPart(_recipePrompt('Распознай рецепт блюда по изображению.')),
        ]);

      case _RecipeFileKind.pdf:
        if (bytes.length > _maxInlineBytes) {
          throw GeminiException('PDF слишком большой (более 15 МБ). Уменьшите файл.');
        }
        return _scanRecipeFromParts(
          [
            {
              'inline_data': {
                'mime_type': 'application/pdf',
                'data': await compute(_encodeBytes, bytes),
              },
            },
            _textPart(_recipePrompt('Распознай рецепт из PDF-документа.')),
          ],
          timeout: _documentTimeout,
        );

      case _RecipeFileKind.text:
        final content = decodeTextBytes(bytes).trim();
        if (content.isEmpty) {
          throw GeminiException('Файл пустой.');
        }
        final truncated = content.length > _maxRecipeTextChars
            ? content.substring(0, _maxRecipeTextChars)
            : content;
        return _scanRecipeFromParts(
          [
            _textPart(
              _recipePrompt('Распознай рецепт из текста. Текст документа:\n'
                  '"""\n$truncated\n"""'),
            ),
          ],
          timeout: _documentTimeout,
        );

      case _RecipeFileKind.unsupported:
        throw GeminiException(
          'Неподдерживаемый формат файла рецепта '
          '(поддерживаются JPG, PNG, WEBP, PDF, TXT).',
        );
    }
  }

  /// Общий промпт разбора рецепта (фото/PDF/текст).
  String _recipePrompt(String task) =>
      '$task '
      'Верни СТРОГО JSON без пояснений:\n'
      '{"name":"название блюда на русском",'
      '"category":"одна из: Холодные закуски, Салаты, Горячее, Гарниры, Десерты, Напитки",'
      '"yieldGrams":выход_1_порции_в_граммах,'
      '"ingredients":[{"name":"название продукта-сырья на русском","nettoGrams":вес_нетто_г}],'
      '"description":"технология приготовления по шагам"}\n'
      'Правила: ингредиенты — сырье (мука, куриное филе, масло), а не готовые блюда; '
      'граммовки — нетто на 1 порцию, если рецепт на несколько порций — пересчитай на 1; '
      'если выход не указан — просуммируй нетто ингредиентов; '
      'числа с десятичной точкой, без единиц измерения в числовых полях.';

  /// Общий разбор ответа рецепта в [ScannedRecipe].
  ScannedRecipe _parseRecipe(String text) {
    try {
      return ScannedRecipe.fromJson(_decodeRecipeJson(text));
    } on GeminiException {
      rethrow;
    } catch (e, st) {
      debugPrint('Gemini scanRecipe parse failed: ${e.runtimeType}: $e\n$st');
      throw GeminiException('Не удалось разобрать ответ ИИ. Попробуйте другое фото.');
    }
  }

  /// JSON рецепта: модель может вернуть как объект, так и массив рецептов
  /// (например, на фото страница с несколькими закусками) — берём первый.
  Map<String, dynamic> _decodeRecipeJson(String text) {
    final cleaned = _stripJsonFence(text);
    if (cleaned.startsWith('[')) {
      try {
        final decoded = jsonDecode(cleaned);
        if (decoded is List) {
          for (final item in decoded) {
            final map = _toMap(item);
            if (map != null) return map;
          }
        }
      } catch (_) {
        // Упадём в общий разбор ниже — он даст понятную ошибку.
      }
    }
    return _decodeJson(text);
  }

  /// Нормализация списка ингредиентов через Cloudflare Worker (LLM-нормализатор).
  /// [steps] — текст шагов рецепта для контекста при определении типа жира/муки.
  ///
  /// Контракт запроса:
  ///   POST {base}/normalize-ingredients
  ///   {"ingredients":[{"raw_name":"яичко","amount":50,"unit":"г"}],"steps":"…"}
  /// Контракт ответа — JSON с полем `ingredients` (см. NormalizationResult):
  ///   {"ingredients":[{"raw_name","canonical_name","amount","unit",
  ///                     "is_homonym","needs_clarification","candidates":[]}]}
  Future<NormalizationResult> normalizeIngredients(
    List<NormalizationInput> ingredients, {
    String? steps,
  }) async {
    if (ingredients.isEmpty) return const NormalizationResult();

    final payload = jsonEncode({
      'ingredients': ingredients.map((e) => e.toJson()).toList(),
      if (steps != null && steps.trim().isNotEmpty) 'steps': steps.trim(),
    });

    // Сетевые/таймаут-сбои уже классифицированы в _authorizedSend.
    final response = await _authorizedSend(
      (authHeader) => http
          .post(
            Uri.parse(_normalizeBase),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': authHeader,
            },
            body: payload,
          )
          .timeout(_timeout),
      label: 'Нормализация ингредиентов',
      retryable: true,
    );
    if (response.statusCode != 200) {
      throw _httpException(response);
    }
    try {
      final text = utf8.decode(response.bodyBytes);
      return NormalizationResult.fromJson(_decodeJson(text));
    } catch (_) {
      throw GeminiException('Не удалось разобрать ответ нормализатора.');
    }
  }

  // ---------- Внутренняя кухня ----------

  static const _kbjuJsonRule =
      'Верни СТРОГО JSON без пояснений: '
      '{"kcal":ккал,"protein":белки_г,"fat":жиры_г,"carbs":углеводы_г} '
      '(значения на 100 г, числа с десятичной точкой).';

  String _itemsPrompt(String task) =>
      '$task Все цены — в белорусских рублях (BYN), как в документе, без конвертации. '
      'Верни СТРОГО JSON без пояснений:\n'
      '{"items":[{"name":"наименование товара на русском",'
      '"category":"одна из: ${_productCategories().join(', ')}",'
      '"unit":"кг|г|л|мл|шт",'
      '"quantity":количество_в_единицах_unit,'
      '"pricePerUnit":цена_BYN_за_1_едини_unit,'
      '"totalWeightGrams":общий_вес_позиции_в_граммах_или_null}]}\n'
      'Правила: для каждого товара выбери наиболее подходящую category '
      'строго из списка выше (дословно), при сомнении — «Прочее»; '
      'если в строке количество и сумма — вычисли цену за единицу; '
      'для штучных товаров укажи общий вес в граммах, если он есть; '
      'не включай итоговые строки, скидки, налоги, пакеты, доставку и услуги; '
      'названия очищай от артикулов и штрихкодов; числа с десятичной точкой.';

  /// Общий промпт для разбора заказа в черновик `OrderImportDraft`.
  String _orderPrompt(String task) =>
      '$task\n'
      'Верни СТРОГО JSON без пояснений по схеме:\n'
      '{"customer":"имя заказчика или null",'
      '"guestCount":количество_гостей_или_null,'
      '"eventDate":"дата в формате YYYY-MM-DD или null",'
      '"comment":"комментарий или пустая строка",'
      '"dishes":[{"name":"название блюда",'
      '"portions":количество_порций_или_null,'
      '"pricePerPortion":цена_за_порцию_или_null,'
      '"yieldGrams":выход_порции_в_граммах_или_null}]}\n'
      'Правила: не выдумывай позиции и блюда, которых нет в источнике; '
      'если данных нет — используй null (для comment — пустую строку); '
      'порции, цену за порцию и выход указывай только если они есть в источнике; '
      'числа — с десятичной точкой, без единиц измерения; '
      'цены — в BYN, если валюта не указана иначе.';

  /// Актуальный список категорий продуктов: из настроек, если база открыта,
  /// иначе стандартный. [override] нужен для массовой рассортировки.
  List<String> _productCategories([List<String>? override]) {
    if (override != null && override.isNotEmpty) return override;
    final db = DatabaseService.instance;
    final categories = db.isInitialized
        ? db.getSettings().productCategories
        : AppSettings.kDefaultProductCategories;
    return categories.isEmpty ? AppSettings.kDefaultProductCategories : categories;
  }

  /// Сопоставляет ответ ИИ со списком категорий (точно или без регистра).
  static String? _matchCategory(String? raw, List<String> available) {
    final value = (raw ?? '').trim();
    if (value.isEmpty) return null;
    for (final category in available) {
      if (category == value) return category;
    }
    final lower = value.toLowerCase();
    for (final category in available) {
      if (category.toLowerCase() == lower) return category;
    }
    return null;
  }


  Map<String, dynamic> _textPart(String text) => {'text': text};

  Future<Map<String, dynamic>> _imagePart(File image) async {
    final path = image.path;
    try {
      final length = await image.length();
      if (length > _maxInlineBytes) {
        throw GeminiException('Фото слишком большое (более 15 МБ).');
      }
      // Чтение и base64-кодирование до 15 МБ — вне UI-изолята.
      final data = await compute(_encodeImageFile, path);
      return {
        'inline_data': {'mime_type': _imageMime(path), 'data': data},
      };
    } on GeminiException {
      rethrow;
    } catch (_) {
      throw GeminiException('Не удалось прочитать изображение.');
    }
  }

  static String _imageMime(String path) {
    final ext = path.split('.').last.toLowerCase();
    switch (ext) {
      case 'png':
        return 'image/png';
      case 'webp':
        return 'image/webp';
      case 'heic':
        return 'image/heic';
      case 'heif':
        return 'image/heif';
      default:
        return 'image/jpeg';
    }
  }

  /// Безопасно приводит JSON-объект к `Map<String, dynamic>`.
  static Map<String, dynamic>? _toMap(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) {
      return {
        for (final entry in value.entries) entry.key.toString(): entry.value,
      };
    }
    return null;
  }

  static List<dynamic> _toList(dynamic value) => value is List ? value : const [];

  static String _stringOf(dynamic value) => value is String ? value : '';

  /// Причина повтора для ответа 200: пустой ответ Gemini либо текст,
  /// который не парсится в JSON с полной структурой КБЖУ (например, обрезан).
  String? _kbjuRetryReason(http.Response response) {
    if (response.statusCode != 200) return null;
    try {
      final body = _toMap(jsonDecode(utf8.decode(response.bodyBytes)));
      if (body == null) {
        return 'сбой парсинга: неожиданный формат ответа Gemini';
      }
      // Контракт воркера: либо `{text}`, либо Gemini-совместимый `candidates`.
      final rawText = body['text'];
      final String text;
      if (rawText is String) {
        text = rawText;
      } else {
        final rawCandidates = body['candidates'];
        if (rawCandidates is! List || rawCandidates.isEmpty) {
          return 'сбой парсинга: Gemini не вернул результат';
        }
        final candidate = _toMap(rawCandidates.first);
        final content = _toMap(candidate?['content']);
        text = _toList(content?['parts']).map((part) {
          final map = _toMap(part);
          final partText = map?['text'];
          return partText is String ? partText : '';
        }).join();
      }
      if (text.trim().isEmpty) {
        return 'сбой парсинга: пустой ответ Gemini';
      }
      final Map<String, dynamic> json;
      try {
        json = _decodeJson(text);
      } catch (e) {
        return 'сбой парсинга JSON КБЖУ: $e';
      }
      for (final key in const ['kcal', 'protein', 'fat', 'carbs']) {
        if (!json.containsKey(key) || !_isKbjuNumber(json[key])) {
          return 'сбой парсинга JSON КБЖУ: нет корректного поля "$key"';
        }
      }
      return null;
    } catch (e) {
      return 'сбой парсинга ответа Gemini (возможно, обрезан): $e';
    }
  }

  static bool _isKbjuNumber(dynamic value) {
    if (value is num) return value.isFinite;
    if (value is String) {
      final parsed = double.tryParse(value.trim().replaceAll(',', '.'));
      return parsed != null && parsed.isFinite;
    }
    return false;
  }

  // ---------- Схемы Structured Outputs (responseSchema) ----------

  static const Map<String, dynamic> _kbjuSchema = {
    'type': 'OBJECT',
    'properties': {
      'kcal': {'type': 'NUMBER'},
      'protein': {'type': 'NUMBER'},
      'fat': {'type': 'NUMBER'},
      'carbs': {'type': 'NUMBER'},
    },
    'required': ['kcal', 'protein', 'fat', 'carbs'],
  };

  static const Map<String, dynamic> _itemsSchema = {
    'type': 'OBJECT',
    'properties': {
      'items': {
        'type': 'ARRAY',
        'items': {
          'type': 'OBJECT',
          'properties': {
            'name': {'type': 'STRING'},
            'category': {'type': 'STRING'},
            'unit': {'type': 'STRING'},
            'quantity': {'type': 'NUMBER', 'nullable': true},
            'pricePerUnit': {'type': 'NUMBER'},
            'totalWeightGrams': {'type': 'NUMBER', 'nullable': true},
          },
          'required': ['name', 'category', 'unit', 'pricePerUnit'],
        },
      },
    },
    'required': ['items'],
  };

  static const Map<String, dynamic> _orderSchema = {
    'type': 'OBJECT',
    'properties': {
      'customer': {'type': 'STRING', 'nullable': true},
      'guestCount': {'type': 'INTEGER', 'nullable': true},
      'eventDate': {'type': 'STRING', 'nullable': true},
      'comment': {'type': 'STRING'},
      'dishes': {
        'type': 'ARRAY',
        'items': {
          'type': 'OBJECT',
          'properties': {
            'name': {'type': 'STRING'},
            'portions': {'type': 'NUMBER', 'nullable': true},
            'pricePerPortion': {'type': 'NUMBER', 'nullable': true},
            'yieldGrams': {'type': 'NUMBER', 'nullable': true},
          },
          'required': ['name'],
        },
      },
    },
    'required': ['customer', 'guestCount', 'eventDate', 'comment', 'dishes'],
  };

  static const Map<String, dynamic> _categoriesSchema = {
    'type': 'OBJECT',
    'properties': {
      'items': {
        'type': 'ARRAY',
        'items': {
          'type': 'OBJECT',
          'properties': {
            'id': {'type': 'STRING'},
            'category': {'type': 'STRING'},
          },
          'required': ['id', 'category'],
        },
      },
    },
    'required': ['items'],
  };

  static const Map<String, dynamic> _tableColumnsSchema = {
    'type': 'OBJECT',
    'properties': {
      'name': {'type': 'INTEGER', 'nullable': true},
      'unit': {'type': 'INTEGER', 'nullable': true},
      'price': {'type': 'INTEGER', 'nullable': true},
      'quantity': {'type': 'INTEGER', 'nullable': true},
      'weight': {'type': 'INTEGER', 'nullable': true},
      'headerRows': {'type': 'INTEGER'},
      'weightUnit': {'type': 'STRING', 'nullable': true},
    },
    'required': ['name', 'unit', 'price', 'headerRows'],
  };

  static const Map<String, dynamic> _recipeSchema = {
    'type': 'OBJECT',
    'properties': {
      'name': {'type': 'STRING'},
      'category': {'type': 'STRING'},
      'yieldGrams': {'type': 'NUMBER'},
      'ingredients': {
        'type': 'ARRAY',
        'items': {
          'type': 'OBJECT',
          'properties': {
            'name': {'type': 'STRING'},
            'nettoGrams': {'type': 'NUMBER'},
          },
          'required': ['name', 'nettoGrams'],
        },
      },
      'description': {'type': 'STRING'},
    },
    'required': ['name', 'category', 'yieldGrams', 'ingredients', 'description'],
  };

  /// Мультимодальный запрос generateContent, возвращает текст ответа.
  Future<String> _ask({
    required List<Map<String, dynamic>> parts,
    String? Function(http.Response response)? retryReason,
    Map<String, dynamic>? responseSchema,
    String? label,
    Duration timeout = _timeout,
  }) async {
    final models = await _resolveModels();
    // Модель передаётся в теле — воркер проксирует запрос в Gemini.
    final basePayload = <String, dynamic>{
      'contents': [
        {'role': 'user', 'parts': parts},
      ],
      'generationConfig': {
        'temperature': 0.1,
        'responseMimeType': 'application/json',
        'responseSchema': ?responseSchema,
      },
    };

    http.Response? response;
    for (final model in models) {
      final payload = jsonEncode({'model': model, ...basePayload});
      final current = await _authorizedSend(
        (authHeader) => http
            .post(
              Uri.parse(_generateBase),
              headers: {
                'Content-Type': 'application/json',
                'Authorization': authHeader,
              },
              body: payload,
            )
            .timeout(timeout),
        label: label == null ? 'Gemini $model' : '$label / $model',
        retryReason: retryReason,
        retryable: true,
      );

      // 402/429 — нет квоты, 404 — модель недоступна: пробуем следующую
      // подходящую flash-модель из fallback-списка.
      if (current.statusCode == 402 ||
          current.statusCode == 429 ||
          current.statusCode == 404) {
        debugPrint(
          'Gemini fallback: модель $model вернула HTTP ${current.statusCode}, '
          'пробуем следующую из ${models.length}',
        );
        response = current;
        continue;
      }
      if (current.statusCode != 200) {
        throw _httpException(current);
      }
      // Запоминаем удачную модель как приоритетную для следующих запросов.
      if (models.isNotEmpty && models.first != model) {
        _cachedModels = [model, ...models.where((m) => m != model)];
      }
      response = current;
      break;
    }

    if (response == null) {
      throw GeminiException('Нет доступных моделей Gemini.');
    }
    if (response.statusCode != 200) {
      throw _httpException(response);
    }

    final Map<String, dynamic> body;
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      final map = _toMap(decoded);
      if (map == null) {
        throw GeminiException('Не удалось разобрать ответ ИИ. Попробуйте еще раз.');
      }
      body = map;
    } on GeminiException {
      rethrow;
    } catch (_) {
      throw GeminiException('Не удалось разобрать ответ ИИ. Попробуйте еще раз.');
    }

    // Контракт воркера: либо `{text}`, либо Gemini-совместимый `candidates`.
    final rawText = body['text'];
    if (rawText is String) {
      if (rawText.trim().isEmpty) {
        throw GeminiException('Gemini вернул пустой ответ. Попробуйте еще раз.');
      }
      return rawText;
    }

    final rawCandidates = body['candidates'];
    if (rawCandidates is! List || rawCandidates.isEmpty) {
      if (rawCandidates is List) {
        final feedback = _toMap(body['promptFeedback']);
        final reason = feedback?['blockReason'];
        throw GeminiException(
          'Gemini не вернул результат${reason == null ? '' : ' ($reason)'}.',
        );
      }
      throw GeminiException('Не удалось разобрать ответ ИИ. Попробуйте еще раз.');
    }
    final candidate = _toMap(rawCandidates.first);
    if (candidate == null) {
      throw GeminiException('Не удалось разобрать ответ ИИ. Попробуйте еще раз.');
    }
    final rawContent = candidate['content'];
    if (rawContent != null && rawContent is! Map) {
      throw GeminiException('Не удалось разобрать ответ ИИ. Попробуйте еще раз.');
    }
    final content = _toMap(rawContent);
    final rawParts = content?['parts'];
    if (rawParts != null && rawParts is! List) {
      throw GeminiException('Не удалось разобрать ответ ИИ. Попробуйте еще раз.');
    }
    final buffer = StringBuffer();
    for (final part in _toList(rawParts)) {
      final map = _toMap(part);
      final partText = map?['text'];
      if (partText is String) buffer.write(partText);
    }
    final text = buffer.toString();
    if (text.trim().isEmpty) {
      throw GeminiException('Gemini вернул пустой ответ. Попробуйте еще раз.');
    }
    return text;
  }

  GeminiException _httpException(http.Response response) => GeminiException(
        _httpError(response),
        transient:
            HttpRetry.retryStatuses.contains(response.statusCode) ||
            response.statusCode == 408 ||
            response.statusCode >= 500,
      );

  String _httpError(http.Response response) {
    String detail = '';
    try {
      final body = _toMap(jsonDecode(utf8.decode(response.bodyBytes)));
      final error = _toMap(body?['error']);
      final message = error?['message'];
      if (message is String) detail = message;
    } catch (_) {}
    final raw = utf8.decode(response.bodyBytes, allowMalformed: true).trim();
    if (detail.isEmpty) detail = raw.replaceAll(RegExp(r'\s+'), ' ');
    if (detail.length > 200) detail = '${detail.substring(0, 200)}…';
    final reason = '(HTTP ${response.statusCode}${detail.isEmpty ? '' : ': $detail'})';
    switch (response.statusCode) {
      case 400:
        return 'Ошибка запроса к Gemini $reason';
      case 401:
        return 'Сессия истекла. Для работы ИИ-функций необходимо войти в аккаунт заново $reason';
      case 403:
        return 'Доступ к ИИ-функциям запрещён $reason';
      case 402:
      case 429:
        return 'Превышен лимит запросов Gemini (нет квоты). Повторите позже $reason';
      case 404:
        return 'Модель Gemini недоступна $reason';
      default:
        return 'Gemini API вернул ошибку $reason';
    }
  }

  /// Снимает markdown-ограждения ```json ... ``` с ответа модели.
  String _stripJsonFence(String text) {
    var cleaned = text.trim();
    if (cleaned.startsWith('```')) {
      cleaned =
          cleaned.replaceAll(RegExp(r'^```[a-zA-Z]*\s*'), '').replaceAll(RegExp(r'\s*```$'), '');
    }
    return cleaned;
  }

  /// JSON из ответа: снимает markdown-ограждения и лишний текст.
  Map<String, dynamic> _decodeJson(String text) {
    var cleaned = _stripJsonFence(text);
    final start = cleaned.indexOf('{');
    final end = cleaned.lastIndexOf('}');
    if (start >= 0 && end > start) cleaned = cleaned.substring(start, end + 1);
    final dynamic decoded;
    try {
      decoded = jsonDecode(cleaned);
    } catch (e) {
      final preview = cleaned.length > 4000 ? cleaned.substring(0, 4000) : cleaned;
      debugPrint('Gemini JSON decode failed: ${e.runtimeType}: $e | raw=$preview');
      throw GeminiException('Не удалось разобрать ответ ИИ. Попробуйте другое фото.');
    }
    final map = _toMap(decoded);
    if (map == null) {
      final preview = cleaned.length > 300 ? cleaned.substring(0, 300) : cleaned;
      debugPrint('Gemini JSON is not object (${decoded.runtimeType}) | raw=$preview');
      throw GeminiException('Не удалось разобрать ответ ИИ. Попробуйте другое фото.');
    }
    return map;
  }

  KbjuResult _parseKbju(String text) {
    try {
      return KbjuResult.fromJson(_decodeJson(text));
    } on GeminiException {
      rethrow;
    } catch (_) {
      throw GeminiException('Не удалось разобрать ответ ИИ. Попробуйте еще раз.');
    }
  }

  OrderImportDraft _parseOrderDraft(String text, OrderImportSource source) {
    final json = _decodeJson(text);
    if (json.isEmpty) {
      throw GeminiException('Не удалось разобрать ответ ИИ. Попробуйте еще раз.');
    }
    try {
      return OrderImportDraft.fromJson(json).copyWith(source: source);
    } on GeminiException {
      rethrow;
    } catch (_) {
      throw GeminiException('Не удалось разобрать ответ ИИ. Попробуйте еще раз.');
    }
  }

  List<ScannedItem> _parseItems(String text) {
    final List<dynamic> rawItems;
    // Модель может вернуть как {"items":[...]}, так и голый массив [...] —
    // поддерживаем оба формата, иначе валидный ответ отбрасывается как ошибка разбора.
    final cleaned = _stripJsonFence(text);
    if (cleaned.startsWith('[')) {
      final start = cleaned.indexOf('[');
      final end = cleaned.lastIndexOf(']');
      final dynamic decoded;
      try {
        decoded = jsonDecode(
          start >= 0 && end > start ? cleaned.substring(start, end + 1) : cleaned,
        );
      } catch (_) {
        throw GeminiException('Не удалось разобрать ответ ИИ. Попробуйте другое фото.');
      }
      if (decoded is! List) {
        throw GeminiException('Не удалось разобрать ответ ИИ. Попробуйте другое фото.');
      }
      rawItems = decoded;
    } else {
      final json = _decodeJson(text);
      final raw = json['items'];
      if (raw != null && raw is! List) {
        throw GeminiException('В документе не найдено позиций с ценами.');
      }
      rawItems = _toList(raw);
    }
    final items = <ScannedItem>[];
    for (final raw in _toList(rawItems)) {
      final map = _toMap(raw);
      if (map == null) continue;
      try {
        final item = ScannedItem.fromJson(map);
        if (item.name.isNotEmpty && item.pricePerUnit > 0) items.add(item);
      } catch (_) {
        // Поврежденная позиция не должна ронять разбор остальных.
      }
    }
    if (items.isEmpty) {
      throw GeminiException('В документе не найдено позиций с ценами.');
    }
    return items;
  }
}

/// Читает файл изображения и кодирует в base64 в фоновом изоляте.
String _encodeImageFile(String path) {
  final bytes = File(path).readAsBytesSync();
  return base64Encode(bytes);
}

/// Кодирует байты файла в base64 (вызывается через compute).
String _encodeBytes(Uint8List bytes) => base64Encode(bytes);

enum _RecipeFileKind { image, pdf, text, unsupported }

/// Формат файла рецепта: сначала по сигнатуре бинарных форматов, затем по
/// расширению (для TXT и файлов без распознаваемой сигнатуры).
_RecipeFileKind _recipeFileKind(String name, Uint8List bytes) {
  if (_hasSignature(bytes, const [0x25, 0x50, 0x44, 0x46])) {
    return _RecipeFileKind.pdf;
  }
  if (_detectRecipeImageMime(bytes) != null) {
    return _RecipeFileKind.image;
  }
  final ext = _fileExtension(name);
  switch (ext) {
    case 'pdf':
      return _RecipeFileKind.pdf;
    case 'jpg':
    case 'jpeg':
    case 'png':
    case 'webp':
      return _RecipeFileKind.image;
    case 'txt':
      return _RecipeFileKind.text;
    default:
      return _RecipeFileKind.unsupported;
  }
}

String _recipeImageMime(String name, Uint8List bytes) {
  final bySignature = _detectRecipeImageMime(bytes);
  if (bySignature != null) return bySignature;
  switch (_fileExtension(name)) {
    case 'png':
      return 'image/png';
    case 'webp':
      return 'image/webp';
    default:
      return 'image/jpeg';
  }
}

String? _detectRecipeImageMime(List<int> bytes) {
  if (_hasSignature(bytes, const [0xFF, 0xD8, 0xFF])) return 'image/jpeg';
  if (_hasSignature(
    bytes,
    const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
  )) {
    return 'image/png';
  }
  if (bytes.length >= 12 &&
      _asciiAt(bytes, 0, 4) == 'RIFF' &&
      _asciiAt(bytes, 8, 4) == 'WEBP') {
    return 'image/webp';
  }
  return null;
}

bool _hasSignature(List<int> bytes, List<int> signature) {
  if (bytes.length < signature.length) return false;
  for (var i = 0; i < signature.length; i++) {
    if (bytes[i] != signature[i]) return false;
  }
  return true;
}

String _asciiAt(List<int> bytes, int offset, int length) {
  if (offset + length > bytes.length) return '';
  return String.fromCharCodes(bytes.sublist(offset, offset + length));
}

String _fileExtension(String name) {
  final base = name.replaceAll('\\', '/').split('/').last;
  final dot = base.lastIndexOf('.');
  if (dot <= 0 || dot == base.length - 1) return '';
  return base.substring(dot + 1).toLowerCase();
}