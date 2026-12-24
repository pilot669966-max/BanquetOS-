import 'dart:async';

import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../models/team_member.dart';
import '../services/role_service.dart';
import '../theme/app_theme.dart';
import '../widgets/banquet_pattern_background.dart';
import '../widgets/empty_state_cta.dart';
import '../widgets/team/audit_log_sheet.dart';
import '../widgets/team/team_invite_dialog.dart';
import '../widgets/team/team_member_card.dart';
import '../widgets/team/team_role_dialog.dart';

/// Экран управления локальной командой и ролями.
class TeamScreen extends StatefulWidget {
  const TeamScreen({super.key});

  @override
  State<TeamScreen> createState() => _TeamScreenState();
}

class _TeamScreenState extends State<TeamScreen> {
  @override
  void initState() {
    super.initState();
    unawaited(RoleService.instance.init());
  }

  Future<void> _inviteMember() async {
    final member = await showDialog<TeamMember>(
      context: context,
      builder: (_) => const TeamInviteDialog(),
    );
    if (!mounted || member == null) return;
    _showMessage('${member.name} добавлен в команду как ${member.role.label}');
  }

  Future<void> _changeRole(TeamMember member) async {
    final newRole = await showDialog<TeamRole>(
      context: context,
      builder: (_) => TeamRoleChangeDialog(member: member),
    );
    if (!mounted || newRole == null) return;
    final result = await RoleService.instance.changeRole(member.id, newRole);
    if (!mounted) return;
    if (result.isSuccess) {
      _showMessage('Роль участника ${member.name}: ${newRole.label}');
    } else {
      _showMessage(result.error ?? 'Не удалось изменить роль');
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _openAuditLog() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const AuditLogSheet(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final service = RoleService.instance;
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final members = service.members;
        final canManage = service.canManageTeam;
        return BanquetPatternBackground(
          child: Scaffold(
            backgroundColor: Colors.transparent,
            appBar: AppBar(
              title: const Text('Команда'),
              actions: [
                IconButton(
                  tooltip: 'Журнал действий',
                  onPressed: _openAuditLog,
                  icon: const Icon(LucideIcons.history),
                ),
                IconButton(
                  tooltip: 'Пригласить участника',
                  onPressed: canManage ? _inviteMember : null,
                  icon: const Icon(LucideIcons.userPlus),
                ),
              ],
            ),
            body: members.isEmpty
                ? EmptyStateCta(
                    icon: LucideIcons.users,
                    title: 'В команде пока никого нет',
                    message: canManage
                        ? 'Пригласите первого участника и назначьте ему роль.'
                        : 'У вашей роли нет прав на управление командой.',
                    actionLabel: canManage ? 'Пригласить' : null,
                    actionIcon: LucideIcons.userPlus,
                    onAction: canManage ? _inviteMember : null,
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    children: [
                      TeamAccessBanner(
                        role: service.currentRole,
                        canManage: canManage,
                      ),
                      const SizedBox(height: 16),
                      TeamSectionHeader(count: members.length),
                      const SizedBox(height: 8),
                      for (var i = 0; i < members.length; i++) ...[
                        if (i > 0) const SizedBox(height: 8),
                        TeamMemberCard(
                          member: members[i],
                          isCurrent: members[i].id == service.currentMember?.id,
                          onTap: canManage
                              ? () => _changeRole(members[i])
                              : null,
                        ),
                      ],
                      const SizedBox(height: 16),
                      if (canManage)
                        ElevatedButton.icon(
                          onPressed: _inviteMember,
                          icon: const Icon(LucideIcons.userPlus, size: 18),
                          label: const Text('Пригласить участника'),
                        )
                      else
                        Text(
                          'Изменение ролей и приглашение участников доступно '
                          'только владельцу, администратору или менеджеру.',
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall!
                              .copyWith(fontSize: 12.5),
                        ),
                    ],
                  ),
          ),
        );
      },
    );
  }
}

/// Плитка перехода «Команда» для экрана настроек.
class TeamSettingsTile extends StatelessWidget {
  const TeamSettingsTile({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    return Container(
      decoration: cardDecoration(context: context),
      child: Material(
        type: MaterialType.transparency,
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 16),
          leading: Icon(LucideIcons.users, color: c.accent),
          title: Text(
            'Команда',
            style: theme.textTheme.bodyMedium!.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          subtitle: Text(
            'Участники, роли и права доступа',
            style: theme.textTheme.bodySmall!.copyWith(fontSize: 12.5),
          ),
          trailing: const Icon(LucideIcons.chevronRight, size: 18),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const TeamScreen()),
          ),
        ),
      ),
    );
  }
}
