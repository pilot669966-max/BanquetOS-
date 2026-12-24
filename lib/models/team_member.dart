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

/// Роли команды. Порядок значений соответствует старшинству неявно,
/// а конкретные права описаны в `RoleService` (матрица `RolePermission`).
enum TeamRole {
  owner,
  admin,
  manager,
  cook,
  viewer;

  /// Восстанавливает роль из JSON; неизвестное/повреждённое значение
  /// трактуется как [TeamRole.viewer] (наименьшие права).
  static TeamRole fromName(Object? raw, {TeamRole fallback = TeamRole.viewer}) {
    if (raw is! String) return fallback;
    final normalized = raw.trim().toLowerCase();
    for (final role in TeamRole.values) {
      if (role.name == normalized) return role;
    }
    return fallback;
  }

  String get label {
    switch (this) {
      case TeamRole.owner:
        return 'Владелец';
      case TeamRole.admin:
        return 'Администратор';
      case TeamRole.manager:
        return 'Менеджер';
      case TeamRole.cook:
        return 'Повар';
      case TeamRole.viewer:
        return 'Наблюдатель';
    }
  }

  /// Краткое описание ограничений роли для UI и предупреждений.
  String get description {
    switch (this) {
      case TeamRole.owner:
        return 'Полный доступ: цены, заказы, склад, настройки и управление командой.';
      case TeamRole.admin:
        return 'Цены, заказы, склад, настройки и команда. Нельзя менять и удалять владельца.';
      case TeamRole.manager:
        return 'Цены, заказы и склад. Настройки и управление командой недоступны.';
      case TeamRole.cook:
        return 'Заказы и склад. Цены, настройки и управление командой недоступны.';
      case TeamRole.viewer:
        return 'Только просмотр. Любые изменения недоступны.';
    }
  }
}

/// Участник локальной команды.
/// Хранится под ключом [id]; для удаления используется tombstone
/// (`updatedAt`/`deletedAt`), чтобы запись можно было синхронизировать.
class TeamMember {
  TeamMember({
    required String id,
    required String name,
    String email = '',
    this.role = TeamRole.viewer,
    DateTime? updatedAt,
    DateTime? deletedAt,
  })  : id = _requiredId(id),
        name = _normalizeName(name),
        email = email.trim().toLowerCase(),
        updatedAt = (updatedAt ?? DateTime.now()).toUtc(),
        deletedAt = deletedAt?.toUtc();

  final String id;
  final String name;
  final String email;
  final TeamRole role;
  final DateTime updatedAt;
  final DateTime? deletedAt;

  bool get isDeleted => deletedAt != null;

  /// Инициалы для аватара: первая буква имени и фамилии (если есть).
  String get initials {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .toList(growable: false);
    if (parts.isEmpty) return '?';
    final first = parts.first.substring(0, 1).toUpperCase();
    if (parts.length == 1) return first;
    return '$first${parts[1].substring(0, 1).toUpperCase()}';
  }

  TeamMember copyWith({
    String? name,
    String? email,
    TeamRole? role,
    DateTime? updatedAt,
    DateTime? deletedAt,
  }) {
    return TeamMember(
      id: id,
      name: name ?? this.name,
      email: email ?? this.email,
      role: role ?? this.role,
      updatedAt: updatedAt ?? this.updatedAt,
      deletedAt: deletedAt ?? this.deletedAt,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'email': email,
        'role': role.name,
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        if (deletedAt != null)
          'deletedAt': deletedAt!.toUtc().toIso8601String(),
      };

  factory TeamMember.fromJson(Map<String, dynamic> json) {
    final rawUpdatedAt = _dateOrNull(json['updatedAt']);
    final deletedAt = _dateOrNull(json['deletedAt']);
    // Если дата отсутствует в повреждённых данных — используем эпоху,
    // чтобы запись считалась самой старой и не перетирала свежие изменения.
    final updatedAt = rawUpdatedAt ??
        deletedAt ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final rawName = json['name'];
    final rawEmail = json['email'];
    return TeamMember(
      id: _requiredId(json['id']),
      name: rawName is String ? rawName : '',
      email: rawEmail is String ? rawEmail : '',
      role: TeamRole.fromName(json['role']),
      updatedAt: updatedAt,
      deletedAt: deletedAt,
    );
  }
}

String _normalizeName(String raw) {
  final trimmed = raw.trim();
  return trimmed.isEmpty ? 'Участник' : trimmed;
}
