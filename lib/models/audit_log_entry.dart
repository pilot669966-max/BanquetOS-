import 'team_member.dart';

DateTime? _dateOrNull(Object? value) {
  if (value is DateTime) return value.toUtc();
  if (value is num) {
    return DateTime.fromMillisecondsSinceEpoch(value.round(), isUtc: true);
  }
  if (value is String) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    return DateTime.tryParse(trimmed)?.toUtc();
  }
  return null;
}

String _requiredId(Object? value) {
  final trimmed = value is String ? value.trim() : '';
  if (trimmed.isEmpty) {
    throw const FormatException('Некорректное поле "id"');
  }
  return trimmed;
}

String _optionalText(Object? value) {
  if (value is! String) return '';
  return value.trim();
}

const Set<String> _sensitiveKeyParts = <String>{
  'password',
  'token',
  'secret',
  'pin',
  'пароль',
  'токен',
};

/// Убирает потенциально чувствительные ключи и ограничивает размер метаданных.
Map<String, String> _sanitizeMetadata(Map<String, String>? raw) {
  if (raw == null || raw.isEmpty) return const <String, String>{};
  final result = <String, String>{};
  for (final entry in raw.entries) {
    if (result.length >= 12) break;
    final key = entry.key.trim();
    if (key.isEmpty) continue;
    final lowerKey = key.toLowerCase();
    if (_sensitiveKeyParts.any(lowerKey.contains)) continue;
    final value = entry.value.trim();
    if (value.isEmpty) continue;
    result[key] =
        value.length > 180 ? '${value.substring(0, 180)}…' : value;
  }
  return result;
}

/// Тип критического действия в журнале аудита.
enum AuditActionType {
  priceChange('Изменение цены'),
  productCreate('Новый продукт'),
  productUpdate('Изменение продукта'),
  productDelete('Удаление продукта'),
  productMerge('Слияние дублей'),
  orderDelete('Удаление заказа'),
  stockMovement('Движение склада'),
  stockDelete('Удаление движения'),
  roleChange('Смена роли'),
  memberInvite('Приглашение участника'),
  memberRemove('Удаление участника'),
  other('Прочее');

  const AuditActionType(this.label);

  final String label;

  /// Восстанавливает тип из JSON; неизвестное значение трактуется как [other].
  static AuditActionType fromName(Object? raw) {
    if (raw is! String) return AuditActionType.other;
    final normalized = raw.trim().toLowerCase();
    for (final type in AuditActionType.values) {
      if (type.name.toLowerCase() == normalized) return type;
    }
    return AuditActionType.other;
  }
}

/// Запись журнала критических действий.
///
/// Хранится локально в Hive-box `audit_log` под ключом [id]. Поддерживает
/// tombstone (`updatedAt`/`deletedAt`) и жёсткий лимит записей, чтобы журнал
/// не раздувал локальное хранилище и payload синхронизации. Чувствительные
/// данные (пароли, токены) в описание и метаданные не попадают.
class AuditLogEntry {
  AuditLogEntry({
    String? id,
    required this.type,
    required DateTime date,
    String? actorId,
    String? actorName,
    this.actorRole = TeamRole.owner,
    String description = '',
    Map<String, String>? metadata,
    DateTime? createdAt,
    DateTime? updatedAt,
    DateTime? deletedAt,
  })  : id = (id != null && id.trim().isNotEmpty) ? id.trim() : newId(date),
        date = date.toUtc(),
        actorId = _optionalText(actorId).isEmpty
            ? 'system'
            : _optionalText(actorId),
        actorName = _optionalText(actorName).isEmpty
            ? 'Система'
            : _optionalText(actorName),
        description = _optionalText(description),
        metadata = _sanitizeMetadata(metadata),
        createdAt = (createdAt ?? date).toUtc(),
        updatedAt = (updatedAt ?? createdAt ?? date).toUtc(),
        deletedAt = deletedAt?.toUtc();

  static int _idCounter = 0;

  /// Стабильный уникальный ключ записи.
  static String newId(DateTime date) {
    _idCounter++;
    final stamp = date.toUtc().microsecondsSinceEpoch.toRadixString(36);
    return 'audit_${stamp}_${_idCounter.toRadixString(36)}';
  }

  final String id;
  final AuditActionType type;
  final DateTime date;
  final String actorId;
  final String actorName;
  final TeamRole actorRole;
  final String description;
  final Map<String, String> metadata;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? deletedAt;

  bool get isDeleted => deletedAt != null;

  AuditLogEntry copyWith({
    AuditActionType? type,
    DateTime? date,
    String? actorId,
    String? actorName,
    TeamRole? actorRole,
    String? description,
    Map<String, String>? metadata,
    DateTime? createdAt,
    DateTime? updatedAt,
    DateTime? deletedAt,
  }) {
    return AuditLogEntry(
      id: id,
      type: type ?? this.type,
      date: date ?? this.date,
      actorId: actorId ?? this.actorId,
      actorName: actorName ?? this.actorName,
      actorRole: actorRole ?? this.actorRole,
      description: description ?? this.description,
      metadata: metadata ?? this.metadata,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      deletedAt: deletedAt ?? this.deletedAt,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'type': type.name,
        'date': date.toUtc().toIso8601String(),
        'actorId': actorId,
        'actorName': actorName,
        'actorRole': actorRole.name,
        'description': description,
        if (metadata.isNotEmpty) 'metadata': metadata,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        if (deletedAt != null) 'deletedAt': deletedAt!.toUtc().toIso8601String(),
      };

  factory AuditLogEntry.fromJson(Map<String, dynamic> json) {
    final updatedAt = _dateOrNull(json['updatedAt']);
    final deletedAt = _dateOrNull(json['deletedAt']);
    final date = _dateOrNull(json['date']) ?? updatedAt ?? deletedAt;
    if (date == null) {
      throw const FormatException('Некорректное поле "date"');
    }
    final rawMetadata = json['metadata'];
    final metadata = <String, String>{};
    if (rawMetadata is Map) {
      for (final entry in rawMetadata.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is String && value != null) {
          metadata[key] = value.toString();
        }
      }
    }
    return AuditLogEntry(
      id: _requiredId(json['id']),
      type: AuditActionType.fromName(json['type']),
      date: date,
      actorId: json['actorId'] is String ? json['actorId'] as String : null,
      actorName:
          json['actorName'] is String ? json['actorName'] as String : null,
      actorRole: TeamRole.fromName(json['actorRole']),
      description:
          json['description'] is String ? json['description'] as String : '',
      metadata: metadata,
      createdAt: _dateOrNull(json['createdAt']),
      updatedAt: updatedAt,
      deletedAt: deletedAt,
    );
  }
}
