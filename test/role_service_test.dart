import 'dart:convert';
import 'dart:io';

import 'package:chef_book/data/database_service.dart';
import 'package:chef_book/models/auth_models.dart';
import 'package:chef_book/models/team_member.dart';
import 'package:chef_book/services/auth_service.dart';
import 'package:chef_book/services/role_service.dart';
import 'package:chef_book/services/sync_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final db = DatabaseService.instance;
  final fixedNow = DateTime.utc(2026, 12, 25, 12);
  const secureStorage = FlutterSecureStorage();

  Future<AuthService> makeAuth({
    bool withSession = false,
    bool online = false,
  }) async {
    FlutterSecureStorage.setMockInitialValues(
      withSession
          ? {
              AuthService.kTrialStartedAtKey: fixedNow.toIso8601String(),
              AuthService.kSessionTokenKey: 'test-access-token',
              AuthService.kUserEmailKey: 'owner@example.com',
              AuthService.kUserIdKey: 'user-1',
            }
          : {},
    );
    final auth = AuthService(
      storage: secureStorage,
      now: () => fixedNow,
      supabaseUrl: 'https://example.supabase.co',
      supabaseKey: 'anon-key',
    );
    await auth.init();
    if (withSession && online) auth.reportOnline();
    return auth;
  }

  Future<RoleService> makeRoleService({
    AuthService? auth,
    String storageKey = RoleService.defaultStorageKey,
  }) async {
    final effectiveAuth = auth ?? await makeAuth();
    final service = RoleService(
      storageKey: storageKey,
      authService: effectiveAuth,
    );
    await service.init();
    return service;
  }

  setUpAll(() async {
    final dir =
        await Directory.systemTemp.createTemp('chefbook_role_service_test');
    await db.init(path: dir.path);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await db.clearAllData();
  });

  group('Матрица прав', () {
    test('roleAllows покрывает owner/admin/manager/cook/viewer', () {
      for (final permission in RolePermission.values) {
        expect(RoleService.roleAllows(TeamRole.owner, permission), isTrue);
        expect(RoleService.roleAllows(TeamRole.admin, permission), isTrue);

        final managerAllowed = permission == RolePermission.editPrices ||
            permission == RolePermission.editOrders ||
            permission == RolePermission.editWarehouse;
        expect(
          RoleService.roleAllows(TeamRole.manager, permission),
          managerAllowed,
        );

        final cookAllowed = permission == RolePermission.editOrders ||
            permission == RolePermission.editWarehouse;
        expect(RoleService.roleAllows(TeamRole.cook, permission), cookAllowed);

        expect(RoleService.roleAllows(TeamRole.viewer, permission), isFalse);
      }
    });

    test('текущая роль применяется к can* после переключения участника',
        () async {
      final service = await makeRoleService();
      expect(service.currentRole, TeamRole.owner);
      expect(service.canEditPrices, isTrue);
      expect(service.canEditOrders, isTrue);
      expect(service.canEditWarehouse, isTrue);
      expect(service.canEditSettings, isTrue);
      expect(service.canManageTeam, isTrue);

      final expected = <TeamRole, Map<RolePermission, bool>>{
        TeamRole.admin: {
          RolePermission.editPrices: true,
          RolePermission.editOrders: true,
          RolePermission.editWarehouse: true,
          RolePermission.editSettings: true,
          RolePermission.manageTeam: true,
        },
        TeamRole.manager: {
          RolePermission.editPrices: true,
          RolePermission.editOrders: true,
          RolePermission.editWarehouse: true,
          RolePermission.editSettings: false,
          RolePermission.manageTeam: false,
        },
        TeamRole.cook: {
          RolePermission.editPrices: false,
          RolePermission.editOrders: true,
          RolePermission.editWarehouse: true,
          RolePermission.editSettings: false,
          RolePermission.manageTeam: false,
        },
        TeamRole.viewer: {
          RolePermission.editPrices: false,
          RolePermission.editOrders: false,
          RolePermission.editWarehouse: false,
          RolePermission.editSettings: false,
          RolePermission.manageTeam: false,
        },
      };

      final created = <TeamRole, TeamMember>{};
      for (final role in expected.keys) {
        final invited = await service.inviteMember(
          name: 'Участник ${role.name}',
          email: '${role.name}@example.com',
          role: role,
        );
        expect(invited.isSuccess, isTrue);
        created[role] = invited.member!;
      }

      for (final entry in expected.entries) {
        final role = entry.key;
        expect(await service.setCurrentMember(created[role]!.id), isTrue);
        expect(service.currentRole, role);
        for (final permission in RolePermission.values) {
          expect(
            service.can(permission),
            entry.value[permission],
            reason: '${role.name} / ${permission.name}',
          );
        }
      }
    });
  });

  group('Опасные операции для viewer/cook', () {
    Future<void> expectBlockedForRole(TeamRole role) async {
      final service = await makeRoleService();
      final actor = (await service.inviteMember(
        name: 'Исполнитель',
        email: '${role.name}@example.com',
        role: role,
      ))
          .member!;
      final target = (await service.inviteMember(
        name: 'Цель',
        email: 'target_${role.name}@example.com',
        role: TeamRole.manager,
      ))
          .member!;

      expect(await service.setCurrentMember(actor.id), isTrue);
      expect(service.canManageTeam, isFalse);

      final invite = await service.inviteMember(
        name: 'Новый',
        email: 'new_${role.name}@example.com',
      );
      expect(invite.isSuccess, isFalse);
      expect(invite.error, contains('Недостаточно прав'));

      final changed = await service.changeRole(target.id, TeamRole.admin);
      expect(changed.isSuccess, isFalse);
      expect(changed.error, contains('Недостаточно прав'));

      final removed = await service.removeMember(target.id);
      expect(removed.isSuccess, isFalse);
      expect(removed.error, contains('Недостаточно прав'));

      expect(service.members.any((m) => m.id == target.id), isTrue);
    }

    test('viewer не может приглашать/менять роль/удалять', () async {
      await expectBlockedForRole(TeamRole.viewer);
    });

    test('cook не может приглашать/менять роль/удалять', () async {
      await expectBlockedForRole(TeamRole.cook);
    });
  });

  group('Смена ролей и защита владельца', () {
    test('admin не может менять/удалять владельца и назначать владельца',
        () async {
      final service = await makeRoleService();
      final owner = service.currentMember!;
      final admin = (await service.inviteMember(
        name: 'Админ',
        email: 'admin@example.com',
        role: TeamRole.admin,
      ))
          .member!;
      final manager = (await service.inviteMember(
        name: 'Менеджер',
        email: 'manager@example.com',
        role: TeamRole.manager,
      ))
          .member!;

      expect(await service.setCurrentMember(admin.id), isTrue);

      final assignOwner = await service.inviteMember(
        name: 'Новый владелец',
        email: 'owner2@example.com',
        role: TeamRole.owner,
      );
      expect(assignOwner.isSuccess, isFalse);

      final demoteOwner = await service.changeRole(owner.id, TeamRole.admin);
      expect(demoteOwner.isSuccess, isFalse);
      expect(demoteOwner.error, contains('Только владелец'));

      final removeOwner = await service.removeMember(owner.id);
      expect(removeOwner.isSuccess, isFalse);
      expect(removeOwner.error, contains('Только владелец'));

      final changeManager =
          await service.changeRole(manager.id, TeamRole.viewer);
      expect(changeManager.isSuccess, isTrue);
      expect(changeManager.member!.role, TeamRole.viewer);

      final removeManager = await service.removeMember(manager.id);
      expect(removeManager.isSuccess, isTrue);
    });

    test('последнего владельца нельзя снять или удалить', () async {
      final service = await makeRoleService();
      final owner = service.currentMember!;
      expect(service.currentRole, TeamRole.owner);

      final demote = await service.changeRole(owner.id, TeamRole.admin);
      expect(demote.isSuccess, isFalse);
      expect(demote.error, contains('последнего владельца'));

      final remove = await service.removeMember(owner.id);
      expect(remove.isSuccess, isFalse);
      expect(remove.error, contains('последнего владельца'));

      expect(service.currentRole, TeamRole.owner);
      expect(
        service.members.where((m) => m.role == TeamRole.owner),
        hasLength(1),
      );

      final secondOwner = (await service.inviteMember(
        name: 'Второй владелец',
        email: 'owner2@example.com',
        role: TeamRole.owner,
      ))
          .member!;
      expect(service.currentMember!.id, owner.id);

      final demoteWithBackup = await service.changeRole(owner.id, TeamRole.admin);
      expect(demoteWithBackup.isSuccess, isTrue);
      expect(
        service.allMembers
            .where((m) => !m.isDeleted && m.role == TeamRole.owner),
        hasLength(1),
      );
      expect(
        service.allMembers.singleWhere((m) => m.role == TeamRole.owner).id,
        secondOwner.id,
      );
    });
  });

  group('Локальное состояние и tombstone', () {
    test('смена роли и удаление сохраняются и читаются после перезагрузки',
        () async {
      final service = await makeRoleService();
      final target = (await service.inviteMember(
        name: 'Цель',
        email: 'target@example.com',
        role: TeamRole.viewer,
      ))
          .member!;

      final changed = await service.changeRole(target.id, TeamRole.manager);
      expect(changed.isSuccess, isTrue);
      expect(changed.member!.role, TeamRole.manager);
      expect(
        service.members.singleWhere((m) => m.id == target.id).role,
        TeamRole.manager,
      );

      final removed = await service.removeMember(target.id);
      expect(removed.isSuccess, isTrue);
      expect(service.members.any((m) => m.id == target.id), isFalse);
      final tombstone =
          service.allMembers.singleWhere((m) => m.id == target.id);
      expect(tombstone.isDeleted, isTrue);
      expect(tombstone.deletedAt, isNotNull);
      expect(tombstone.role, TeamRole.manager);

      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(RoleService.defaultStorageKey);
      expect(raw, isNotNull);
      final decoded = jsonDecode(raw!) as Map<String, dynamic>;
      expect(decoded['version'], RoleService.schemaVersion);
      final membersJson = (decoded['members'] as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      final archived =
          membersJson.singleWhere((m) => m['id'] == target.id);
      expect(archived['role'], 'manager');
      expect(archived['deletedAt'], isNotNull);

      final reloaded = RoleService(
        authService: await makeAuth(),
      );
      await reloaded.init();
      expect(reloaded.members.any((m) => m.id == target.id), isFalse);
      expect(
        reloaded.allMembers.any((m) => m.id == target.id && m.isDeleted),
        isTrue,
      );
      expect(reloaded.currentRole, TeamRole.owner);
    });

    test('повреждённый JSON сбрасывается к безопасному владельцу', () async {
      SharedPreferences.setMockInitialValues({
        RoleService.defaultStorageKey: '{broken json',
      });
      final service = await makeRoleService();
      expect(service.currentRole, TeamRole.owner);
      expect(service.members, hasLength(1));
      expect(service.currentMember!.id, 'local_owner');
    });
  });

  group('Локальный guard auth-сессии', () {
    test('без сессии локальная работа не блокируется', () async {
      final auth = await makeAuth();
      expect(auth.isLoggedIn, isFalse);

      final service = await makeRoleService(auth: auth);
      expect(service.hasActiveOnlineAuthSession, isFalse);
      expect(service.sensitiveActionBlockedReason(), isNull);

      final invited = await service.inviteMember(
        name: 'Повар',
        email: 'cook@example.com',
        role: TeamRole.cook,
      );
      expect(invited.isSuccess, isTrue);
    });

    test('офлайн-сессия использует локальный fallback', () async {
      final auth = await makeAuth(withSession: true);
      expect(auth.isLoggedIn, isTrue);
      expect(auth.statusNotifier.value.isOffline, isTrue);
      expect(auth.statusNotifier.value.state, AuthAccessState.authenticated);

      final service = await makeRoleService(auth: auth);
      expect(service.hasActiveOnlineAuthSession, isFalse);
      expect(service.sensitiveActionBlockedReason(), isNull);

      final invited = await service.inviteMember(
        name: 'Повар',
        email: 'cook@example.com',
        role: TeamRole.cook,
      );
      expect(invited.isSuccess, isTrue);
    });

    test('онлайн-сессия: смена текущей роли сразу ограничивает операции',
        () async {
      final auth = await makeAuth(withSession: true, online: true);
      final service = await makeRoleService(auth: auth);
      expect(service.hasActiveOnlineAuthSession, isTrue);
      expect(service.sensitiveActionBlockedReason(), isNull);

      final cook = (await service.inviteMember(
        name: 'Повар',
        email: 'cook@example.com',
        role: TeamRole.cook,
      ))
          .member!;
      expect(await service.setCurrentMember(cook.id), isTrue);
      expect(service.currentRole, TeamRole.cook);
      expect(
        service.sensitiveActionBlockedReason(),
        'Недостаточно прав для управления командой',
      );

      final invite = await service.inviteMember(
        name: 'Ещё один',
        email: 'another@example.com',
      );
      expect(invite.isSuccess, isFalse);
      expect(invite.error, contains('Недостаточно прав'));
      // Guard не создаёт новых сессий и не меняет токен.
      expect(auth.isLoggedIn, isTrue);
      expect(auth.accessToken, 'test-access-token');
      expect(service.hasActiveOnlineAuthSession, isTrue);
    });

    test('онлайн-сессия с неактуальным статусом блокирует операции',
        () async {
      final auth = await makeAuth(withSession: true, online: true);
      final service = await makeRoleService(auth: auth);

      auth.statusNotifier.value =
          const AuthStatus(state: AuthAccessState.unauthenticated);
      expect(service.hasActiveOnlineAuthSession, isFalse);
      expect(
        service.sensitiveActionBlockedReason(),
        'Сессия не активна: требуется повторный вход',
      );

      final invite = await service.inviteMember(
        name: 'Повар',
        email: 'cook@example.com',
      );
      expect(invite.isSuccess, isFalse);
      expect(invite.error, 'Сессия не активна: требуется повторный вход');
    });
  });

  group('Обратная совместимость', () {
    test('TeamMember.fromJson терпим к старым и неизвестным полям', () {
      final member = TeamMember.fromJson({
        'id': 'old-1',
        'name': '  Старый Участник ',
        'email': 'Old@Example.COM',
        'role': 'some_future_role',
        'serverId': 'abc',
        'syncVersion': 7,
      });
      expect(member.id, 'old-1');
      expect(member.name, 'Старый Участник');
      expect(member.email, 'old@example.com');
      expect(member.role, TeamRole.viewer);
      expect(
        member.updatedAt,
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      );
      expect(member.isDeleted, isFalse);

      final json = member.toJson();
      expect(json.containsKey('serverId'), isFalse);
      expect(json.containsKey('syncVersion'), isFalse);
      expect(json['role'], 'viewer');
    });

    test('старый payload без version/updatedAt загружается и сохраняется',
        () async {
      final raw = jsonEncode({
        'currentMemberId': 'owner-old',
        'members': [
          {
            'id': 'owner-old',
            'name': 'Старый Владелец',
            'email': 'owner@old.test',
            'role': 'owner',
          },
          {
            'id': 'u-2',
            'name': 'Неизвестная роль',
            'role': 'superadmin',
          },
        ],
      });
      SharedPreferences.setMockInitialValues({
        RoleService.defaultStorageKey: raw,
      });

      final service = await makeRoleService();
      expect(service.currentMember?.id, 'owner-old');
      expect(service.currentRole, TeamRole.owner);
      expect(
        service.members.singleWhere((m) => m.id == 'u-2').role,
        TeamRole.viewer,
      );

      final invited = await service.inviteMember(
        name: 'Новый',
        email: 'new@example.com',
      );
      expect(invited.isSuccess, isTrue);

      final prefs = await SharedPreferences.getInstance();
      final saved = jsonDecode(prefs.getString(RoleService.defaultStorageKey)!)
          as Map<String, dynamic>;
      expect(saved['version'], RoleService.schemaVersion);
      final savedMembers = (saved['members'] as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      final savedOwner =
          savedMembers.singleWhere((m) => m['id'] == 'owner-old');
      expect(savedOwner['updatedAt'], isNotNull);
      expect(savedOwner.containsKey('serverId'), isFalse);
    });
  });

  group('Изоляция ролей и аудита от sync/export/backup', () {
    test('export/merge/sync payload не содержат роли, участников и аудит',
        () async {
      final service = await makeRoleService();
      final member = (await service.inviteMember(
        name: 'Секретный Участник',
        email: 'secret@example.com',
        role: TeamRole.manager,
      ))
          .member!;
      await service.changeRole(member.id, TeamRole.cook);
      await service.removeMember(member.id);

      expect(db.loadAuditLogEntries(), isNotEmpty);
      final prefs = await SharedPreferences.getInstance();
      final roleStateBefore =
          prefs.getString(RoleService.defaultStorageKey);
      expect(roleStateBefore, isNotNull);

      const forbiddenKeys = [
        'role_service_state_v1',
        'team_members',
        'audit_log',
        'roles',
        'teamMembers',
      ];

      final exported = db.exportAll();
      for (final key in forbiddenKeys) {
        expect(
          exported.containsKey(key),
          isFalse,
          reason: 'exportAll не должен содержать $key',
        );
      }
      final exportedJson = jsonEncode(exported);
      expect(exportedJson.contains('secret@example.com'), isFalse);
      expect(exportedJson.contains('Секретный Участник'), isFalse);

      final delta = db.exportDelta();
      for (final key in forbiddenKeys) {
        expect(
          delta.containsKey(key),
          isFalse,
          reason: 'exportDelta не должен содержать $key',
        );
      }

      final limited = SyncService.limitSyncPayloadForTest(delta);
      for (final key in forbiddenKeys) {
        expect(limited.containsKey(key), isFalse);
      }

      final auditCountBefore = db.loadAuditLogEntries().length;
      final merged = await db.mergeAll({
        'role_service_state_v1': <String, dynamic>{
          'version': 1,
          'members': [
            {
              'id': 'remote',
              'name': 'Remote',
              'role': 'owner',
            },
          ],
        },
        'audit_log': [
          {
            'id': 'remote-audit',
            'description': 'Remote',
          },
        ],
        'team_members': [
          {
            'id': 'remote-member',
            'role': 'owner',
          },
        ],
      });
      expect(merged, 0);
      expect(prefs.getString(RoleService.defaultStorageKey), roleStateBefore);
      expect(db.loadAuditLogEntries().length, auditCountBefore);
      expect(service.members.any((m) => m.id == 'remote'), isFalse);
      expect(
        service.members.any((m) => m.id == 'remote-member'),
        isFalse,
      );
    });
  });
}
