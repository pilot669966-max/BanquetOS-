import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../models/scan_results.dart';
import 'keys_service.dart';

/// Ошибка ИИ-распознавания с сообщением для пользователя.
class GeminiException implements Exception {
  GeminiException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Клиент Gemini API (мультимодальные запросы фото/текст/PDF, Этап 5).
/// Ключ берется из flutter_secure_storage или .env через KeysService.
class GeminiService {
  GeminiService._();

  static final GeminiService instance = GeminiService._();

  static const _model = 'gemini-2.5-flash';
  static const _baseUrl =
      'https://generativelanguage.googleapis.com/v1beta/models/$_model:generateContent';
  static const _timeout = Duration(seconds: 120);
  static const _maxInlineBytes = 15 * 1024 * 1024;

  // ---------- Публичные методы распознавания ----------

  /// Чек/накладная (фото) -> список позиций с ценами BYN.
  Future<List<ScannedItem>> scanReceipt(File image) async {
    final text = await _ask(
      parts: [
        _imagePart(image),
        _textPart(_itemsPrompt(
          'Распознай бумажный чек или накладную на фото. '
          'Извлеки все товарные позиции с количеством и ценами.',
        )),
      ],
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
    );
    return _parseItems(text);
  }

  /// Этикетка упаковки (фото) -> КБЖУ на 100 г.
  Future<KbjuResult> scanLabel(File image) async {
    final text = await _ask(
      parts: [
        _imagePart(image),
        _textPart(
          'Определи пищевую ценность продукта на 100 г по фото этикетки/упаковки. '
          'Если значения указаны на порцию или на 100 мл — пересчитай на 100 г. '
          '$_kbjuJsonRule Если данных на фото нет — верни нули.',
        ),
      ],
    );
    return KbjuResult.fromJson(_decodeJson(text));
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
    );
    return KbjuResult.fromJson(_decodeJson(text));
  }

  /// Рецепт/ТТК с фото или скриншота -> название, ингредиенты, технология.
  Future<ScannedRecipe> scanRecipe(File image) async {
    final text = await _ask(
      parts: [
        _imagePart(image),
        _textPart(
          'Распознай рецепт блюда (фото страницы, скриншот или рукописный текст). '
          'Верни СТРОГО JSON без пояснений:\n'
          '{"name":"название блюда на русском",'
          '"category":"одна из: Холодные закуски, Салаты, Горячее, Гарниры, Десерты, Напитки",'
          '"yieldGrams":выход_1_порции_в_граммах,'
          '"ingredients":[{"name":"название продукта-сырья на русском","nettoGrams":вес_нетто_г}],'
          '"description":"технология приготовления по шагам"}\n'
          'Правила: ингредиенты — сырье (мука, куриное филе, масло), а не готовые блюда; '
          'граммовки — нетто на 1 порцию, если рецепт на несколько порций — пересчитай на 1; '
          'если выход не указан — просуммируй нетто ингредиентов; '
          'числа с десятичной точкой, без единиц измерения в числовых полях.',
        ),
      ],
    );
    return ScannedRecipe.fromJson(_decodeJson(text));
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
      '"unit":"кг|г|л|мл|шт",'
      '"quantity":количество_в_единицах_unit,'
      '"pricePerUnit":цена_BYN_за_1_едини_unit,'
      '"totalWeightGrams":общий_вес_позиции_в_граммах_или_null}]}\n'
      'Правила: если в строке количество и сумма — вычисли цену за единицу; '
      'для штучных товаров укажи общий вес в граммах, если он есть; '
      'не включай итоговые строки, скидки, налоги, пакеты, доставку и услуги; '
      'названия очищай от артикулов и штрихкодов; числа с десятичной точкой.';

  Map<String, dynamic> _textPart(String text) => {'text': text};

  Map<String, dynamic> _imagePart(File image) {
    final bytes = image.readAsBytesSync();
    if (bytes.length > _maxInlineBytes) {
      throw GeminiException('Фото слишком большое (более 15 МБ).');
    }
    return {
      'inline_data': {'mime_type': _imageMime(image.path), 'data': base64Encode(bytes)},
    };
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

  /// Мультимодальный запрос generateContent, возвращает текст ответа.
  Future<String> _ask({required List<Map<String, dynamic>> parts}) async {
    final key = KeysService.instance.geminiKey;
    if (key == null) {
      throw GeminiException(
        'Ключ Gemini не задан. Добавьте GEMINI_API_KEY в .env '
        'или укажите ключ в «Настройки → Синхронизация и ключи».',
      );
    }

    final http.Response response;
    try {
      response = await http
          .post(
            Uri.parse(_baseUrl),
            headers: {
              'Content-Type': 'application/json',
              'x-goog-api-key': key,
            },
            body: jsonEncode({
              'contents': [
                {'role': 'user', 'parts': parts},
              ],
              'generationConfig': {
                'temperature': 0.1,
                'responseMimeType': 'application/json',
              },
            }),
          )
          .timeout(_timeout);
    } on SocketException {
      throw GeminiException('Нет подключения к интернету.');
    } catch (_) {
      throw GeminiException('Не удалось связаться с Gemini API (таймаут или сеть).');
    }

    if (response.statusCode != 200) {
      throw GeminiException(_httpError(response));
    }

    final body = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    final candidates = body['candidates'] as List<dynamic>?;
    if (candidates == null || candidates.isEmpty) {
      final reason = (body['promptFeedback'] as Map<String, dynamic>?)?['blockReason'];
      throw GeminiException('Gemini не вернул результат${reason == null ? '' : ' ($reason)'}.');
    }
    final content = (candidates.first as Map<String, dynamic>)['content'] as Map<String, dynamic>?;
    final respParts = (content?['parts'] as List<dynamic>?) ?? [];
    final text = respParts
        .map((p) => (p as Map<String, dynamic>)['text'] as String? ?? '')
        .join();
    if (text.trim().isEmpty) {
      throw GeminiException('Gemini вернул пустой ответ. Попробуйте еще раз.');
    }
    return text;
  }

  String _httpError(http.Response response) {
    String detail = '';
    try {
      final body = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      detail = ((body['error'] as Map<String, dynamic>?)?['message'] as String?) ?? '';
    } catch (_) {}
    switch (response.statusCode) {
      case 400:
        return 'Ошибка запроса к Gemini: $detail';
      case 401:
      case 403:
        return 'Ключ Gemini отклонен (проверьте ключ в .env или настройках). $detail';
      case 429:
        return 'Превышен лимит запросов Gemini. Повторите позже.';
      case 404:
        return 'Модель Gemini недоступна для этого ключа. $detail';
      default:
        return 'Gemini API вернул ошибку ${response.statusCode}. $detail';
    }
  }

  /// JSON из ответа: снимает markdown-ограждения и лишний текст.
  Map<String, dynamic> _decodeJson(String text) {
    var cleaned = text.trim();
    if (cleaned.startsWith('```')) {
      cleaned = cleaned.replaceAll(RegExp(r'^```[a-zA-Z]*\s*'), '').replaceAll(RegExp(r'\s*```$'), '');
    }
    final start = cleaned.indexOf('{');
    final end = cleaned.lastIndexOf('}');
    if (start >= 0 && end > start) cleaned = cleaned.substring(start, end + 1);
    try {
      return jsonDecode(cleaned) as Map<String, dynamic>;
    } catch (_) {
      throw GeminiException('Не удалось разобрать ответ ИИ. Попробуйте другое фото.');
    }
  }

  List<ScannedItem> _parseItems(String text) {
    final json = _decodeJson(text);
    final items = (json['items'] as List<dynamic>? ?? [])
        .map((e) => ScannedItem.fromJson(Map<String, dynamic>.from(e as Map)))
        .where((e) => e.name.isNotEmpty && e.pricePerUnit > 0)
        .toList();
    if (items.isEmpty) {
      throw GeminiException('В документе не найдено позиций с ценами.');
    }
    return items;
  }
}