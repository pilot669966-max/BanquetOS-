import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/audit_log_entry.dart';
import '../models/auth_models.dart';
import '../models/team_member.dart';
import 'audit_log_service.dart';
import 'auth_service.dart';

/// Права, которые проверяются в сервисе ролей.
///
/// Матрица ролей:
/// - `owner` — все права, включая смену/удаление владельца;
/// - `admin` — все права, кроме смены роли владельца, удаления владельца
///   и назначения нового владельца;
/// - `manager` — цены, заказы, склад (без настроек и команды);
/// - `cook` — заказы, склад (без цен, настроек и команды);
/// - `viewer` — только просмотр (нет прав на изменения).
enum RolePermission {
  editPrices('Цены'),
  editOrders('Заказы'),
  editWarehouse('Склад'),
  editSettings('Настройки'),
  manageTeam('Команда');

  const RolePermission(this.label);

  final String label;
}

/// Результат операции с командой: либо изменённый участник, либо текст ошибки.
class RoleOperationResult {
  const RoleOperationResult.success([this.member]) : error = null;
  const RoleOperationResult.failure(String message)
      : error = message,
        member = null;

  final TeamMember? member;
  final String? error;

  bool get isSuccess => error == null;
}

class _DecodedState {
  const _DecodedState({
    required this.members,
    required this.currentMemberId,
    required this.repaired,
  });

  final List<TeamMember> members;
  final String currentMemberId;
  final bool repaired;
}

/// Локальный сервис участников и ролей.
///
/// Состояние хранится в `SharedPreferences` под ключом [storageKey] в виде
/// JSON-строки версии [schemaVersion]:
/// ```json
/// {
///   "version": 1,
///   "currentMemberId": "local_owner",
///   "members": [ { "id": "...", "name": "...", "email": "...",
///                  "role": "owner", "updatedAt": "..." } ]
/// }
/// ```
/// Удалённые участники остаются в `members` с полем `deletedAt` (tombstone)
/// для будущей синхронизации. Повреждённые или неполные данные безопасно
/// заменяются состоянием по умолчанию; неизвестные поля игнорируются.
class RoleService extends ChangeNotifier {
  RoleService({
    this.storageKey = defaultStorageKey,
    AuthService? authService,
  }) : _authService = authService ?? AuthService.instance {
    _resetToDefault();
  }

  static const String defaultStorageKey = 'role_service_state_v1';
  static const int schemaVersion = 1;

  static const String _defaultOwnerId = 'local_owner';
  static const String _defaultOwnerName = 'Владелец';
  static const String _defaultOwnerEmail = 'owner@banquetos.local';

  static final RoleService instance = RoleService();

  static final RegExp _emailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

  final String storageKey;
  final AuthService _authService;
  final List<TeamMember> _members = [];
  final Random _random = Random();

  String _currentMemberId = _defaultOwnerId;
  int _idCounter = 0;
  SharedPreferences? _prefs;
  Future<void>? _loadFuture;

  // ---------------------------------------------------------------------------
  // Права
  // ---------------------------------------------------------------------------

  /// Чистая проверка: разрешено ли роли [role] действие [permission].
  static bool roleAllows(TeamRole role, RolePermission permission) {
    switch (role) {
      case TeamRole.owner:
      case TeamRole.admin:
        return true;
      case TeamRole.manager:
        return permission == RolePermission.editPrices ||
            permission == RolePermission.editOrders ||
            permission == RolePermission.editWarehouse;
      case TeamRole.cook:
        return permission == RolePermission.editOrders ||
            permission == RolePermission.editWarehouse;
      case TeamRole.viewer:
        return false;
    }
  }

  static bool isValidEmail(String value) =>
      _emailPattern.hasMatch(value.trim().toLowerCase());

  /// Проверка права для текущей роли устройства.
  bool can(RolePermission permission) => roleAllows(currentRole, permission);

  bool get canEditPrices => can(RolePermission.editPrices);
  bool get canEditOrders => can(RolePermission.editOrders);
  bool get canEditWarehouse => can(RolePermission.editWarehouse);
  bool get canEditSettings => can(RolePermission.editSettings);
  bool get canManageTeam => can(RolePermission.manageTeam);

  // ---------------------------------------------------------------------------
  // Локальный guard активной auth-сессии
  // ---------------------------------------------------------------------------

  /// Активна ли подтверждённая онлайн-сессия (без сетевых вызовов).
  ///
  /// Опирается только на локальное состояние [AuthService]: сохранённый токен,
  /// [AuthStatus.state] и флаг офлайна из [AuthService.statusNotifier].
  bool get hasActiveOnlineAuthSession {
    if (!_authService.isLoggedIn) return false;
    final status = _authService.statusNotifier.value;
    return status.state == AuthAccessState.authenticated && !status.isOffline;
  }

  /// Причина блокировки чувствительной операции (управление командой) или
  /// `null`, если операцию можно продолжать.
  ///
  /// При активной онлайн-сессии сверяет актуальное состояние сессии и текущую
  /// роль (роль пересчитывается каждый раз, поэтому её смена применяется сразу).
  /// Без сессии или в офлайне возвращает `null`: дальше действует только
  /// локальная матрица прав, чтобы не ломать локальную работу. Устройства и
  /// сессии лимитирует сам [AuthService] (`DEVICE_LIMIT_EXCEEDED`), здесь его
  /// лимит не дублируется. Новых сетевых вызовов guard не делает.
  String? sensitiveActionBlockedReason() {
    if (!_authService.isLoggedIn) return null;
    final status = _authService.statusNotifier.value;
    if (status.isOffline) return null;
    if (status.state != AuthAccessState.authenticated) {
      return 'Сессия не активна: требуется повторный вход';
    }
    if (!canManageTeam) {
      return 'Недостаточно прав для управления командой';
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Состояние
  // ---------------------------------------------------------------------------

  /// Активные (не удалённые) участники в порядке добавления.
  List<TeamMember> get members => List.unmodifiable(
        _members.where((member) => !member.isDeleted),
      );

  /// Все участники, включая tombstone-записи (для синхронизации в 4.7).
  List<TeamMember> get allMembers => List.unmodifiable(_members);

  /// Текущий участник устройства (владелец по умолчанию).
  TeamMember? get currentMember {
    final active =
        _members.where((member) => !member.isDeleted).toList(growable: false);
    if (active.isEmpty) return null;
    for (final member in active) {
      if (member.id == _currentMemberId) return member;
    }
    for (final member in active) {
      if (member.role == TeamRole.owner) return member;
    }
    return active.first;
  }

  /// Текущая роль устройства. Если участник не найден — безопасный владелец
  /// (инвариант сервиса: в команде всегда есть хотя бы один активный владелец).
  TeamRole get currentRole => currentMember?.role ?? TeamRole.owner;

  /// Загружает состояние из локального хранилища (идемпотентно).
  Future<void> init() => _ensureLoaded();

  Future<void> _ensureLoaded() => _loadFuture ??= _load();

  Future<void> _load() async {
    String? raw;
    try {
      _prefs = await SharedPreferences.getInstance();
      raw = _prefs?.getString(storageKey);
    } catch (_) {
      // Плагин хранилища недоступен — работаем в памяти на дефолтном состоянии.
      _prefs = null;
    }

    if (raw != null && raw.trim().isNotEmpty) {
      final decoded = _decode(raw);
      if (decoded != null) {
        _members
          ..clear()
          ..addAll(decoded.members);
        _currentMemberId = decoded.currentMemberId;
        final repaired = _normalizeInvariants();
        notifyListeners();
        if (decoded.repaired || repaired) {
          await _persist();
        }
        return;
      }
    }

    // Нет данных или повреждённый JSON — сохраняем дефолтное состояние.
    _resetToDefault();
    notifyListeners();
    await _persist();
  }

  void _resetToDefault() {
    _members
      ..clear()
      ..add(_seedOwner());
    _currentMemberId = _defaultOwnerId;
  }

  TeamMember _seedOwner({DateTime? timestamp}) {
    return TeamMember(
      id: _defaultOwnerId,
      name: _defaultOwnerName,
      email: _defaultOwnerEmail,
      role: TeamRole.owner,
      updatedAt: timestamp ?? DateTime.now().toUtc(),
    );
  }

  /// Приводит загруженное состояние к инвариантам:
  /// есть активный владелец и `currentMemberId` указывает на активного участника.
  /// Возвращает `true`, если данные были исправлены.
  bool _normalizeInvariants() {
    var repaired = false;

    if (!_members.any((member) => !member.isDeleted)) {
      final owner = _seedOwner();
      _members.add(owner);
      _currentMemberId = owner.id;
      return true;
    }

    if (!_members.any(
      (member) => !member.isDeleted && member.role == TeamRole.owner,
    )) {
      var index = _members.indexWhere(
        (member) => !member.isDeleted && member.id == _currentMemberId,
      );
      if (index < 0) {
        index = _members.indexWhere((member) => !member.isDeleted);
      }
      _members[index] = _members[index].copyWith(
        role: TeamRole.owner,
        updatedAt: DateTime.now().toUtc(),
      );
      repaired = true;
    }

    final currentIsActive = _members.any(
      (member) => !member.isDeleted && member.id == _currentMemberId,
    );
    if (!currentIsActive) {
      final owner = _members.firstWhere(
        (member) => !member.isDeleted && member.role == TeamRole.owner,
        orElse: () => _members.firstWhere((member) => !member.isDeleted),
      );
      _currentMemberId = owner.id;
      repaired = true;
    }

    return repaired;
  }

  _DecodedState? _decode(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final map = Map<String, dynamic>.from(decoded);
      final rawMembers = map['members'];
      if (rawMembers is! List) return null;

      var repaired = false;
      final byId = <String, TeamMember>{};
      for (final entry in rawMembers) {
        if (entry is! Map) {
          repaired = true;
          continue;
        }
        try {
          final member = TeamMember.fromJson(Map<String, dynamic>.from(entry));
          final existing = byId[member.id];
          if (existing == null) {
            byId[member.id] = member;
          } else {
            repaired = true;
            if (member.updatedAt.isAfter(existing.updatedAt)) {
              byId[member.id] = member;
            }
          }
        } catch (_) {
          repaired = true;
        }
      }

      final rawCurrent = map['currentMemberId'];
      final current = rawCurrent is String ? rawCurrent.trim() : '';
      return _DecodedState(
        members: byId.values.toList(growable: true),
        currentMemberId: current.isEmpty
            ? (byId.values.isEmpty ? _defaultOwnerId : byId.values.first.id)
            : current,
        repaired: repaired,
      );
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic> _encodeState() => <String, dynamic>{
        'version': schemaVersion,
        'currentMemberId': currentMember?.id ?? _currentMemberId,
        'members': _members
            .map((member) => member.toJson())
            .toList(growable: false),
      };

  Future<void> _persist() async {
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      await prefs.setString(storageKey, jsonEncode(_encodeState()));
    } catch (_) {
      // Запись недоступна — состояние остаётся в памяти до следующего запуска.
    }
  }

  // ---------------------------------------------------------------------------
  // Операции с участниками
  // ---------------------------------------------------------------------------

  TeamMember? _findActive(String memberId) {
    for (final member in _members) {
      if (!member.isDeleted && member.id == memberId) return member;
    }
    return null;
  }

  int _activeOwnerCount() => _members
      .where((member) => !member.isDeleted && member.role == TeamRole.owner)
      .length;

  /// Причина, по которой нельзя пригласить участника, или `null` если можно.
  String? inviteBlockedReason({
    required String name,
    required String email,
    required TeamRole role,
  }) {
    final authBlocked = sensitiveActionBlockedReason();
    if (authBlocked != null) return authBlocked;
    if (!canManageTeam) {
      return 'Недостаточно прав для управления командой';
    }
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) return 'Укажите имя участника';
    if (trimmedName.length > 80) return 'Имя слишком длинное';
    final normalizedEmail = email.trim().toLowerCase();
    if (normalizedEmail.isEmpty) return 'Укажите email';
    if (!isValidEmail(normalizedEmail)) return 'Некорректный email';
    if (_members.any(
      (member) =>
          !member.isDeleted && member.email.toLowerCase() == normalizedEmail,
    )) {
      return 'Участник с таким email уже есть в команде';
    }
    if (role == TeamRole.owner && currentRole != TeamRole.owner) {
      return 'Только владелец может назначить владельца';
    }
    return null;
  }

  /// Локальное «приглашение»: создаёт запись участника (заглушка до сервера).
  Future<RoleOperationResult> inviteMember({
    required String name,
    required String email,
    TeamRole role = TeamRole.viewer,
  }) async {
    await _ensureLoaded();
    final blocked = inviteBlockedReason(
      name: name,
      email: email,
      role: role,
    );
    if (blocked != null) return RoleOperationResult.failure(blocked);

    final now = DateTime.now().toUtc();
    final member = TeamMember(
      id: _generateId(now),
      name: name.trim(),
      email: email.trim().toLowerCase(),
      role: role,
      updatedAt: now,
    );
    _members.add(member);
    await _persist();
    notifyListeners();
    await AuditLogService.instance.log(
      type: AuditActionType.memberInvite,
      description: 'Добавлен участник ${member.name} (${member.role.label})',
      metadata: {'memberId': member.id, 'role': member.role.name},
    );
    return RoleOperationResult.success(member);
  }

  String _generateId(DateTime now) {
    String id;
    do {
      _idCounter++;
      final randomPart = _random.nextInt(1 << 32).toRadixString(36);
      id = 'tm_${now.microsecondsSinceEpoch.toRadixString(36)}_'
          '${_idCounter.toRadixString(36)}_$randomPart';
    } while (_members.any((member) => member.id == id));
    return id;
  }

  /// Причина, по которой нельзя сменить роль [target] на [newRole], или `null`.
  String? roleChangeBlockedReason(TeamMember target, TeamRole newRole) {
    final member = _findActive(target.id);
    if (member == null) return 'Участник не найден';
    final authBlocked = sensitiveActionBlockedReason();
    if (authBlocked != null) return authBlocked;
    if (!canManageTeam) {
      return 'Недостаточно прав для управления командой';
    }
    if (member.role == newRole) return null;
    if (member.role == TeamRole.owner && currentRole != TeamRole.owner) {
      return 'Только владелец может изменить роль владельца';
    }
    if (newRole == TeamRole.owner && currentRole != TeamRole.owner) {
      return 'Только владелец может назначить владельца';
    }
    if (member.role == TeamRole.owner &&
        newRole != TeamRole.owner &&
        _activeOwnerCount() <= 1) {
      return 'Нельзя снять роль с последнего владельца';
    }
    return null;
  }

  bool canChangeRole(TeamMember target, TeamRole newRole) =>
      roleChangeBlockedReason(target, newRole) == null;

  Future<RoleOperationResult> changeRole(
    String memberId,
    TeamRole newRole,
  ) async {
    await _ensureLoaded();
    final member = _findActive(memberId);
    if (member == null) {
      return const RoleOperationResult.failure('Участник не найден');
    }
    final blocked = roleChangeBlockedReason(member, newRole);
    if (blocked != null) return RoleOperationResult.failure(blocked);
    if (member.role == newRole) {
      return RoleOperationResult.success(member);
    }

    final updated = member.copyWith(
      role: newRole,
      updatedAt: DateTime.now().toUtc(),
    );
    final index = _members.indexWhere((item) => item.id == memberId);
    _members[index] = updated;
    await _persist();
    notifyListeners();
    await AuditLogService.instance.log(
      type: AuditActionType.roleChange,
      description:
          'Роль ${updated.name}: ${member.role.label} → ${newRole.label}',
      metadata: {
        'memberId': updated.id,
        'oldRole': member.role.name,
        'newRole': newRole.name,
      },
    );
    return RoleOperationResult.success(updated);
  }

  /// Причина, по которой нельзя удалить [target], или `null`.
  String? removeBlockedReason(TeamMember target) {
    final member = _findActive(target.id);
    if (member == null) return 'Участник не найден';
    final authBlocked = sensitiveActionBlockedReason();
    if (authBlocked != null) return authBlocked;
    if (!canManageTeam) {
      return 'Недостаточно прав для управления командой';
    }
    if (member.role == TeamRole.owner && currentRole != TeamRole.owner) {
      return 'Только владелец может удалить владельца';
    }
    if (member.role == TeamRole.owner && _activeOwnerCount() <= 1) {
      return 'Нельзя удалить последнего владельца';
    }
    return null;
  }

  bool canRemoveMember(TeamMember target) => removeBlockedReason(target) == null;

  /// Помечает участника удалённым (tombstone), не стирая запись.
  Future<RoleOperationResult> removeMember(String memberId) async {
    await _ensureLoaded();
    final member = _findActive(memberId);
    if (member == null) {
      return const RoleOperationResult.failure('Участник не найден');
    }
    final blocked = removeBlockedReason(member);
    if (blocked != null) return RoleOperationResult.failure(blocked);

    final now = DateTime.now().toUtc();
    final tombstone = member.copyWith(deletedAt: now, updatedAt: now);
    final index = _members.indexWhere((item) => item.id == memberId);
    _members[index] = tombstone;

    if (_currentMemberId == memberId) {
      final next = _members.firstWhere(
        (item) => !item.isDeleted && item.role == TeamRole.owner,
        orElse: () => _members.firstWhere((item) => !item.isDeleted),
      );
      _currentMemberId = next.id;
    }

    await _persist();
    notifyListeners();
    await AuditLogService.instance.log(
      type: AuditActionType.memberRemove,
      description: 'Удалён участник ${member.name}',
      metadata: {'memberId': member.id, 'role': member.role.name},
    );
    return RoleOperationResult.success(tombstone);
  }

  /// Привязывает текущую роль устройства к существующему активному участнику
  /// (используется аутентификацией/синхронизацией и тестами).
  Future<bool> setCurrentMember(String memberId) async {
    await _ensureLoaded();
    final member = _findActive(memberId);
    if (member == null) return false;
    if (_currentMemberId == member.id) return true;
    _currentMemberId = member.id;
    await _persist();
    notifyListeners();
    return true;
  }
}
