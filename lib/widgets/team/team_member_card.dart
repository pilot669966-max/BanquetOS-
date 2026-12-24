import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/team_member.dart';
import '../../theme/app_theme.dart';

/// Баннер с текущей ролью пользователя и доступом к управлению командой.
class TeamAccessBanner extends StatelessWidget {
  const TeamAccessBanner({super.key, required this.role, required this.canManage});

  final TeamRole role;
  final bool canManage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    return Container(
      decoration: cardDecoration(context: context),
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(LucideIcons.shield, color: c.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Ваша роль: ${role.label}',
                  style: theme.textTheme.bodyMedium!.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  role.description,
                  style: theme.textTheme.bodySmall!.copyWith(fontSize: 12.5),
                ),
                if (!canManage) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Управление командой недоступно для вашей роли.',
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
        ],
      ),
    );
  }
}

/// Заголовок секции «Участники» со счётчиком.
class TeamSectionHeader extends StatelessWidget {
  const TeamSectionHeader({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(
            'Участники',
            style: theme.textTheme.titleMedium!.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: c.accent.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(kRadiusBadge),
          ),
          child: Text(
            '$count',
            style: theme.textTheme.bodySmall!.copyWith(
              color: c.accent,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}

/// Карточка участника команды с инициалами, ролью и признаком «это вы».
class TeamMemberCard extends StatelessWidget {
  const TeamMemberCard({
    super.key,
    required this.member,
    required this.isCurrent,
    required this.onTap,
  });

  final TeamMember member;
  final bool isCurrent;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    final roleColor = _roleColor(c, member.role);
    return Container(
      decoration: cardDecoration(context: context),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(kRadiusCard),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: roleColor.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    member.initials,
                    style: theme.textTheme.bodyMedium!.copyWith(
                      color: roleColor,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              member.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium!.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (isCurrent) ...[
                            const SizedBox(width: 8),
                            Text(
                              'это вы',
                              style: theme.textTheme.bodySmall!.copyWith(
                                fontSize: 11,
                                color: c.accent,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (member.email.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          member.email,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall!.copyWith(
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: roleColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(kRadiusBadge),
                        ),
                        child: Text(
                          member.role.label,
                          style: theme.textTheme.bodySmall!.copyWith(
                            color: roleColor,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (onTap != null) ...[
                  const SizedBox(width: 8),
                  Icon(
                    LucideIcons.chevronRight,
                    size: 18,
                    color: c.textSecondary,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Color _roleColor(AppThemeColors c, TeamRole role) {
    switch (role) {
      case TeamRole.owner:
        return c.accent;
      case TeamRole.admin:
        return c.accentWarm;
      case TeamRole.manager:
      case TeamRole.cook:
      case TeamRole.viewer:
        return c.textSecondary;
    }
  }
}
