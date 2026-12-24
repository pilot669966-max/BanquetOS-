import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/team_member.dart';
import '../../services/role_service.dart';
import '../../theme/app_theme.dart';

/// Диалог смены роли участника с показом ограничений и блокировок.
class TeamRoleChangeDialog extends StatefulWidget {
  const TeamRoleChangeDialog({super.key, required this.member});

  final TeamMember member;

  @override
  State<TeamRoleChangeDialog> createState() => _TeamRoleChangeDialogState();
}

class _TeamRoleChangeDialogState extends State<TeamRoleChangeDialog> {
  late TeamRole _selected = widget.member.role;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    final service = RoleService.instance;
    final blocked = service.roleChangeBlockedReason(widget.member, _selected);
    final canApply = _selected != widget.member.role && blocked == null;
    return AlertDialog(
      title: const Text('Роль участника'),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.member.name,
                style: theme.textTheme.bodyMedium!.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              for (final role in TeamRole.values) ...[
                _RoleOption(
                  role: role,
                  selected: role == _selected,
                  onTap: () => setState(() => _selected = role),
                ),
                const SizedBox(height: 8),
              ],
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: c.accentWarm.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      LucideIcons.alertTriangle,
                      size: 18,
                      color: c.accentWarm,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Ограничения роли: ${_selected.description}',
                        style: theme.textTheme.bodySmall!.copyWith(
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (blocked != null) ...[
                const SizedBox(height: 8),
                Text(
                  blocked,
                  style: theme.textTheme.bodySmall!.copyWith(
                    fontSize: 12.5,
                    color: c.danger,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Отмена'),
        ),
        TextButton(
          onPressed: canApply ? () => Navigator.of(context).pop(_selected) : null,
          child: const Text('Назначить'),
        ),
      ],
    );
  }
}

class _RoleOption extends StatelessWidget {
  const _RoleOption({
    required this.role,
    required this.selected,
    required this.onTap,
  });

  final TeamRole role;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? c.accent.withValues(alpha: 0.08) : null,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? c.accent : c.cardBorder,
              width: 1,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  role.label,
                  style: theme.textTheme.bodyMedium!.copyWith(
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
              if (selected) Icon(LucideIcons.check, size: 18, color: c.accent),
            ],
          ),
        ),
      ),
    );
  }
}
