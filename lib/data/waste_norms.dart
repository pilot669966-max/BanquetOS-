import 'package:flutter/services.dart' show rootBundle;

import '../models/waste_norm.dart';

/// Репозиторий сезонных норм отходов по сборнику 1982 года.
///
/// Парсит текстовый справочник из `assets/data/normy_othodov_ovoshchi_frukty_1982.txt`:
/// секции, строки `- Продукт | Обработка | XX%` и сезонные диапазоны вида
/// `- С 1 сентября по 31 октября | 25%` внутри заголовка продукта.
class WasteNorms {
  static const String assetPath =
      'assets/data/normy_othodov_ovoshchi_frukty_1982.txt';

  static final WasteNorms _instance = WasteNorms._internal();
  factory WasteNorms() => _instance;
  WasteNorms._internal();

  final List<WasteNorm> _norms = [];
  final Set<String> _productNames = <String>{};
  final Map<String, List<String>> _altNames = <String, List<String>>{};
  bool _loaded = false;

  bool get isLoaded => _loaded;
  List<WasteNorm> get norms => List.unmodifiable(_norms);

  /// Инициализация и парсинг txt-файла из ассетов.
  Future<void> init() async {
    if (_loaded) return;
    try {
      final rawString = await rootBundle.loadString(assetPath);
      _parseNorms(rawString);
    } catch (_) {
      // Если файл недоступен (например, в тестах без rootBundle) —
      // оставляем список пустым, lookup вернёт null (fallback на ручные данные).
      _norms.clear();
      _rebuildIndexes();
    }
    _loaded = true;
  }

  /// Загрузка из строки (для тестов и локальных проверок).
  void loadFromString(String content) {
    _parseNorms(content);
    _loaded = true;
  }

  void _parseNorms(String content) {
    _norms.clear();
    _productNames.clear();
    _altNames.clear();

    final lines = content.replaceAll('\r', '').split('\n');
    var section = 0;
    String? currentProduct;

    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) continue;

      final sectionMatch = RegExp(r'^(\d+)\.\s+').firstMatch(line);
      if (sectionMatch != null) {
        section = int.tryParse(sectionMatch.group(1) ?? '') ?? 0;
        currentProduct = null;
        continue;
      }

      if (!line.startsWith('-')) {
        // В секции сезонных норм заголовок продукта заканчивается двоеточием:
        // «Картофель продовольственный:».
        if (section == 2 && line.endsWith(':')) {
          currentProduct =
              _normalize(line.substring(0, line.length - 1).trim());
        }
        continue;
      }

      final contentPart = line.substring(1).trim();
      if (section == 2 && currentProduct != null) {
        _parseSeasonalLine(currentProduct, contentPart);
      } else {
        _parseRegularLine(contentPart);
      }
    }

    _rebuildIndexes();
  }

  void _rebuildIndexes() {
    _productNames
      ..clear()
      ..addAll(_norms.map((n) => n.productName));
    _altNames.clear();
    for (final name in _productNames) {
      final alt = name
          .replaceAll(RegExp(r'\s*\([^)]*\)\s*'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (alt.isNotEmpty && alt != name) {
        _altNames.putIfAbsent(alt, () => <String>[]).add(name);
      }
    }
  }

  /// Обычная строка `- Продукт | Обработка | XX%` (или несколько процентов через `/`).
  void _parseRegularLine(String contentPart) {
    final parts = contentPart.split('|').map((e) => e.trim()).toList();
    if (parts.length < 3) return;

    final productName = _normalize(parts[0]);
    final processing = parts[1].trim();
    final percents = _extractPercents(parts[2]);
    if (productName.isEmpty || percents.isEmpty) return;

    final labels = processing.split('/').map((e) => e.trim()).toList();
    if (labels.length == percents.length) {
      // Выбираем дефолтный вариант: очищенный/молодой/базовый, но не специальный.
      var bestIndex = 0;
      var bestPriority = 99;
      final types = <WasteNormVariantType>[];
      for (var i = 0; i < labels.length; i++) {
        final type = _classifyVariant(labels[i]);
        types.add(type);
        final priority = _typePriority(type);
        if (priority < bestPriority) {
          bestPriority = priority;
          bestIndex = i;
        }
      }
      for (var i = 0; i < labels.length; i++) {
        _norms.add(WasteNorm(
          productName: productName,
          processingVariant: _normalize(labels[i]),
          periodDescription: 'Круглогодично',
          wastePercent: percents[i],
          startMonth: 1,
          startDay: 1,
          endMonth: 12,
          endDay: 31,
          variantType: types[i],
          isDefault: i == bestIndex,
        ));
      }
      return;
    }

    // Несовпадение числа подписей и процентов (например,
    // «Смородина красная / белая | Удаление веточек | 6% / 7%»):
    // первый процент — базовый, остальные сохраняем как уточнения.
    final baseType = _classifyVariant(processing);
    for (var i = 0; i < percents.length; i++) {
      _norms.add(WasteNorm(
        productName: productName,
        processingVariant: i == 0
            ? _normalize(processing)
            : '${_normalize(processing)} вариант ${i + 1}',
        periodDescription: 'Круглогодично',
        wastePercent: percents[i],
        startMonth: 1,
        startDay: 1,
        endMonth: 12,
        endDay: 31,
        variantType: i == 0 ? baseType : WasteNormVariantType.base,
        isDefault: i == 0,
      ));
    }
  }

  /// Сезонная строка внутри заголовка продукта: `- Период/вариант | XX%`.
  void _parseSeasonalLine(String productName, String contentPart) {
    final parts = contentPart.split('|').map((e) => e.trim()).toList();
    if (parts.length < 2) return;

    final label = parts[0].trim();
    final percents = _extractPercents(parts[1]);
    if (label.isEmpty || percents.isEmpty) return;

    final type = _classifyVariant(label);
    final range =
        _parseSeason(label) ?? const _SeasonRange(1, 1, 12, 31);
    _norms.add(WasteNorm(
      productName: productName,
      processingVariant: _normalize(label),
      periodDescription: label,
      wastePercent: percents.first,
      startMonth: range.startMonth,
      startDay: range.startDay,
      endMonth: range.endMonth,
      endDay: range.endDay,
      variantType: type,
      isDefault: type != WasteNormVariantType.special,
    ));
  }

  /// Парсит описание сезона: «с 1 сентября по 31 октября», «с 1 ноября по 31 декабря»,
  /// «с 1 января по 28 (29) февраля», «с 1 марта», «до 1 сентября» (молодой картофель).
  _SeasonRange? _parseSeason(String label) {
    final l = _normalize(label);
    const monthPattern =
        r'(январ[а-я]*|феврал[а-я]*|март[а-я]*|апрел[а-я]*|ма[яй][а-я]*|июн[а-я]*|июл[а-я]*|август[а-я]*|сентябр[а-я]*|октябр[а-я]*|ноябр[а-я]*|декабр[а-я]*)';

    final startMatch = RegExp(
            r'с\s+(\d{1,2})(?:\s*\(\d+\))?\s+' + monthPattern)
        .firstMatch(l);
    final endMatch = RegExp(
            r'по\s+(\d{1,2})(?:\s*\(\d+\))?\s+' + monthPattern)
        .firstMatch(l);

    if (startMatch != null) {
      final sm = _monthFromText(startMatch.group(2) ?? '');
      if (sm == null) return null;
      final sd = int.tryParse(startMatch.group(1) ?? '') ?? 1;

      if (endMatch != null) {
        final em = _monthFromText(endMatch.group(2) ?? '');
        if (em == null) return null;
        var ed = int.tryParse(endMatch.group(1) ?? '') ?? 31;
        if (em == 2 && l.contains('(29)')) ed = 29;
        return _SeasonRange(sm, sd, em, ed);
      }

      // «с 1 марта», «с 1 января» — открытый конец сезона (до 31 декабря).
      return _SeasonRange(sm, sd, 12, 31);
    }

    final untilMatch = RegExp(
            r'до\s+(\d{1,2})(?:\s*\(\d+\))?\s+' + monthPattern)
        .firstMatch(l);
    if (untilMatch != null) {
      final em = _monthFromText(untilMatch.group(2) ?? '');
      if (em == null) return null;
      final ed = int.tryParse(untilMatch.group(1) ?? '') ?? 1;
      // «до 1 сентября» без явного «с …»: молодой картофель идёт летом
      // (с 1 июня), чтобы не перекрывать зимне-весенние нормы.
      final startMonth = l.contains('молод') ? 6 : 1;
      final startDay = 1;
      final endDate =
          DateTime(2024, em, ed).subtract(const Duration(days: 1));
      return _SeasonRange(startMonth, startDay, endDate.month, endDate.day);
    }

    return null;
  }

  int? _monthFromText(String month) {
    final s = month.toLowerCase();
    if (s.startsWith('январ')) return 1;
    if (s.startsWith('феврал')) return 2;
    if (s.startsWith('март')) return 3;
    if (s.startsWith('апрел')) return 4;
    if (s.startsWith('ма')) return 5;
    if (s.startsWith('июн')) return 6;
    if (s.startsWith('июл')) return 7;
    if (s.startsWith('август')) return 8;
    if (s.startsWith('сентябр')) return 9;
    if (s.startsWith('октябр')) return 10;
    if (s.startsWith('ноябр')) return 11;
    if (s.startsWith('декабр')) return 12;
    return null;
  }

  List<double> _extractPercents(String text) {
    final result = <double>[];
    final regex = RegExp(r'(\d+(?:[.,]\d+)?)\s*%');
    for (final match in regex.allMatches(text)) {
      final raw = match.group(1)?.replaceAll(',', '.');
      final value = raw == null ? null : double.tryParse(raw);
      if (value != null) result.add(value);
    }
    return result;
  }

  WasteNormVariantType _classifyVariant(String label) {
    final l = _normalize(label);
    if (l.contains('с ботвой') ||
        l.contains('на сок') ||
        l.contains('получении сока') ||
        l.contains('для фарширования')) {
      return WasteNormVariantType.special;
    }
    if (l.contains('неочищен')) return WasteNormVariantType.uncleaned;
    if (l.contains('очищен') || l.contains('без кожицы')) {
      return WasteNormVariantType.cleaned;
    }
    if (l.contains('молод')) return WasteNormVariantType.young;
    return WasteNormVariantType.base;
  }

  int _typePriority(WasteNormVariantType type) {
    switch (type) {
      case WasteNormVariantType.cleaned:
        return 0;
      case WasteNormVariantType.young:
        return 0;
      case WasteNormVariantType.base:
        return 1;
      case WasteNormVariantType.uncleaned:
        return 2;
      case WasteNormVariantType.special:
        return 3;
    }
  }

  /// Нормализация названия: регистр, ё → е, дефисы/пунктуация, пробелы.
  static String _normalize(String name) {
    var s = name.toLowerCase().replaceAll('ё', 'е');
    s = s.replaceAll('-', ' ');
    s = s.replaceAll(RegExp(r'[.,;:]'), ' ');
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return s;
  }

  /// Алиасы названий из каталога/рецептов к каноническим названиям справочника.
  static const Map<String, String> _aliases = <String, String>{
    'картофель': 'картофель продовольственный',
    'картошка': 'картофель продовольственный',
    'морковь': 'морковь столовая свежая',
    'морковь столовая': 'морковь столовая свежая',
    'свекла': 'свекла столовая свежая',
    'свекла столовая': 'свекла столовая свежая',
    'лук': 'лук репчатый',
    'лук репка': 'лук репчатый',
    'капуста': 'капуста белокочанная',
    'помидоры': 'помидоры (томаты) свежие',
    'помидор': 'помидоры (томаты) свежие',
    'томаты': 'помидоры (томаты) свежие',
    'томат': 'помидоры (томаты) свежие',
    'огурцы': 'огурцы свежие грунтовые',
    'огурец': 'огурцы свежие грунтовые',
    'клубника': 'земляника (клубника) садовая',
    'земляника': 'земляника (клубника) садовая',
    'кабачки': 'кабачки свежие',
    'кабачок': 'кабачки свежие',
    'редис': 'редис красный',
    'редиска': 'редис красный',
    'петрушка': 'петрушка (зелень)',
    'сельдерей': 'сельдерей (корень)',
    'укроп': 'укроп молодой столовый',
    'чеснок': 'чеснок свежий',
    'баклажаны': 'баклажаны свежие',
    'баклажан': 'баклажаны свежие',
    'перец': 'перец сладкий',
    'горошек': 'горошек зеленый консерв',
    'горошек зеленый': 'горошек зеленый консерв',
    'кукуруза': 'кукуруза в початках',
    'фасоль': 'фасоль овощная (лопатка)',
    'салат': 'салат зеленый',
    'слива': 'слива свежая',
    'яблоки': 'яблоки свежие',
    'яблоко': 'яблоки свежие',
    'груши': 'груши свежие',
    'груша': 'груши свежие',
    'апельсины': 'апельсины свежие',
    'апельсин': 'апельсины свежие',
    'лимоны': 'лимоны свежие',
    'лимон': 'лимоны свежие',
    'мандарины': 'мандарины свежие',
    'мандарин': 'мандарины свежие',
    'бананы': 'бананы свежие',
    'банан': 'бананы свежие',
    'виноград': 'виноград свежий столовый',
    'арбуз': 'арбуз свежий',
    'дыня': 'дыня свежая',
    'абрикосы': 'абрикосы свежие',
    'абрикос': 'абрикосы свежие',
    'вишня': 'вишня свежая',
    'черешня': 'черешня свежая',
    'персики': 'персики свежие',
    'персик': 'персики свежие',
    'чернослив': 'чернослив (сушеный)',
    'крыжовник': 'крыжовник свежий',
    'малина': 'малина свежая',
    'ежевика': 'ежевика свежая',
    'клюква': 'клюква свежая',
    'брусника': 'брусника свежая',
    'черника': 'черника свежая',
    'гранаты': 'гранаты свежие',
    'гранат': 'гранаты свежие',
    'смородина': 'смородина черная',
  };

  /// Поиск канонических названий продуктов справочника для входного названия.
  List<String> _resolveProductNames(String input) {
    final norm = _normalize(input);
    if (norm.isEmpty) return const <String>[];

    // 1. Точное совпадение с названием из справочника.
    if (_productNames.contains(norm)) return <String>[norm];

    // 2. Явный алиас.
    final alias = _aliases[norm];
    if (alias != null && _productNames.contains(alias)) {
      return <String>[alias];
    }

    // 3. Название без скобочных уточнений («Помидоры свежие» ↔ «Помидоры (томаты) свежие»).
    final alt = _altNames[norm];
    if (alt != null && alt.isNotEmpty) return List<String>.of(alt);

    // 4. Входное название — начало канонического («Картофель» → «Картофель продовольственный»).
    final prefix =
        _productNames.where((n) => n.startsWith('$norm ')).toList();
    if (prefix.isNotEmpty) return prefix;

    // 5. Каноническое название — начало входного («Лук репчатый свежий» → «Лук репчатый»).
    final reverse =
        _productNames.where((n) => norm.startsWith('$n ')).toList();
    if (reverse.isNotEmpty) return reverse;

    // 6. Входное название начинается с алиаса + уточнение («Картофель молодой»).
    final keys = _aliases.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final key in keys) {
      if (norm.startsWith('$key ')) {
        final value = _aliases[key]!;
        if (_productNames.contains(value)) return <String>[value];
      }
    }

    return const <String>[];
  }

  bool _matchesVariant(WasteNorm norm, String requested) {
    final req = _normalize(requested);
    if (req.isEmpty) return true;
    final label = norm.processingVariant;

    if (req.contains('неочищен')) {
      return norm.variantType == WasteNormVariantType.uncleaned ||
          label.contains('неочищен');
    }
    if ((req.contains('очищен') && !req.contains('неочищен')) ||
        req.contains('без кожицы')) {
      return norm.variantType == WasteNormVariantType.cleaned ||
          ((norm.variantType == WasteNormVariantType.base ||
                  norm.variantType == WasteNormVariantType.young) &&
              norm.isDefault);
    }
    if (req.contains('молод')) {
      return label.contains('молод') ||
          norm.variantType == WasteNormVariantType.young;
    }
    if (req.contains('с ботвой')) return label.contains('с ботвой');
    if (req.contains('сок')) return label.contains('сок');
    return label.contains(req) || req.contains(label);
  }

  /// Найти процент отхода для продукта на заданную дату.
  ///
  /// [variant] — желаемый вариант обработки (например, «очищенный»,
  /// «неочищенный»). Если не указан, выбирается дефолтный очищенный/базовый
  /// вариант (не «на сок» и не прочие специальные).
  /// Возвращает `null`, если продукт не сопоставлен или норма не найдена.
  double? findWastePercent(String productName, DateTime date,
      [String? variant]) {
    if (_norms.isEmpty) return null;

    final names = _resolveProductNames(productName);
    if (names.isEmpty) return null;
    final nameSet = names.toSet();

    final requested = variant == null ? '' : _normalize(variant);
    final hasRequested = requested.isNotEmpty;

    int? bestIndex;
    var bestPriority = 999;

    for (var i = 0; i < _norms.length; i++) {
      final norm = _norms[i];
      if (!nameSet.contains(norm.productName)) continue;
      if (!norm.matchesDate(date)) continue;
      if (hasRequested && !_matchesVariant(norm, requested)) continue;

      final priority = _typePriority(norm.variantType);
      if (priority < bestPriority) {
        bestPriority = priority;
        bestIndex = i;
      }
    }

    if (bestIndex == null) return null;
    return _norms[bestIndex].wastePercent;
  }
}

class _SeasonRange {
  final int startMonth;
  final int startDay;
  final int endMonth;
  final int endDay;

  const _SeasonRange(this.startMonth, this.startDay, this.endMonth, this.endDay);
}
