/// Теги шаблонов банкетных меню.
const List<String> kMenuTemplateTags = [
  'Банкет',
  'Фуршет',
  'Кофе-брейк',
  'Гриль',
];

String _requiredId(Map<String, dynamic> json, String field) {
  final value = json[field];
  if (value is! String || value.trim().isEmpty) {
    throw FormatException('Некорректное поле "$field"');
  }
  return value;
}

String _stringOr(Map<String, dynamic> json, String field, [String fallback = '']) {
  final value = json[field];
  return value is String ? value : fallback;
}

double _doubleOr(Map<String, dynamic> json, String field, double fallback) {
  final value = json[field];
  return value is num && value.isFinite ? value.toDouble() : fallback;
}

DateTime? _dateOr(Map<String, dynamic> json, String field) {
  final value = json[field];
  return value is String ? DateTime.tryParse(value) : null;
}

/// Позиция шаблона меню: блюдо и базовое количество порций.
class MenuTemplateItem {
  MenuTemplateItem({
    required this.id,
    required this.templateId,
    required this.recipeId,
    this.basePortions = 1,
  });

  final String id;
  final String templateId;
  final String recipeId;
  double basePortions;

  Map<String, dynamic> toJson() => {
        'id': id,
        'templateId': templateId,
        'recipeId': recipeId,
        'basePortions': basePortions,
      };

  factory MenuTemplateItem.fromJson(Map<String, dynamic> json) =>
      MenuTemplateItem(
        id: _requiredId(json, 'id'),
        templateId: _stringOr(json, 'templateId'),
        recipeId: _requiredId(json, 'recipeId'),
        basePortions: _doubleOr(json, 'basePortions', 1),
      );
}

/// Сохранённый набор блюд банкета для быстрого создания заказа.
/// Данные клиента и допрасходы в шаблон не попадают.
class MenuTemplate {
  MenuTemplate({
    required this.id,
    required this.name,
    this.tag = 'Банкет',
    this.baseGuestsCount = 0,
    List<MenuTemplateItem>? items,
    DateTime? createdAt,
    DateTime? updatedAt,
  })  : items = items ?? [],
        createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now();

  final String id;
  String name;
  String tag;
  int baseGuestsCount;
  List<MenuTemplateItem> items;
  final DateTime createdAt;
  DateTime updatedAt;

  MenuTemplate copyWith({
    String? name,
    String? tag,
    int? baseGuestsCount,
    List<MenuTemplateItem>? items,
  }) {
    return MenuTemplate(
      id: id,
      name: name ?? this.name,
      tag: tag ?? this.tag,
      baseGuestsCount: baseGuestsCount ?? this.baseGuestsCount,
      items: items ?? this.items,
      createdAt: createdAt,
      updatedAt: DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'tag': tag,
        'baseGuestsCount': baseGuestsCount,
        'items': items.map((e) => e.toJson()).toList(),
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory MenuTemplate.fromJson(Map<String, dynamic> json) {
    final items = <MenuTemplateItem>[];
    final rawItems = json['items'];
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is! Map) continue;
        final map = <String, dynamic>{};
        var valid = true;
        for (final entry in raw.entries) {
          if (entry.key is! String) {
            valid = false;
            break;
          }
          map[entry.key as String] = entry.value;
        }
        if (!valid) continue;
        try {
          items.add(MenuTemplateItem.fromJson(map));
        } catch (_) {
          // Повреждённую позицию шаблона пропускаем.
        }
      }
    }
    final rawGuests = json['baseGuestsCount'];
    final rawTag = json['tag'];
    return MenuTemplate(
      id: _requiredId(json, 'id'),
      name: _stringOr(json, 'name'),
      tag: rawTag is String && kMenuTemplateTags.contains(rawTag)
          ? rawTag
          : kMenuTemplateTags.first,
      baseGuestsCount:
          rawGuests is num && rawGuests.isFinite ? rawGuests.toInt() : 0,
      items: items,
      createdAt: _dateOr(json, 'createdAt'),
      updatedAt: _dateOr(json, 'updatedAt'),
    );
  }
}
