import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/team_member.dart';
import '../../services/role_service.dart';
import '../../theme/app_theme.dart';

/// Диалог приглашения участника с валидацией имени, email и роли.
class TeamInviteDialog extends StatefulWidget {
  const TeamInviteDialog({super.key});

  @override
  State<TeamInviteDialog> createState() => _TeamInviteDialogState();
}

class _TeamInviteDialogState extends State<TeamInviteDialog> {
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _emailCtrl = TextEditingController();
  TeamRole _role = TeamRole.viewer;
  String? _error;
  bool _submitting = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final service = RoleService.instance;
    final reason = service.inviteBlockedReason(
      name: _nameCtrl.text,
      email: _emailCtrl.text,
      role: _role,
    );
    if (reason != null) {
      setState(() => _error = reason);
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final result = await service.inviteMember(
      name: _nameCtrl.text,
      email: _emailCtrl.text,
      role: _role,
    );
    if (!mounted) return;
    if (result.isSuccess) {
      Navigator.of(context).pop(result.member);
      return;
    }
    setState(() {
      _submitting = false;
      _error = result.error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    final canAssignOwner = RoleService.instance.currentRole == TeamRole.owner;
    return AlertDialog(
      title: const Text('Пригласить участника'),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Локальная заглушка: участник появится в списке на этом '
                'устройстве. Отправка приглашения на email появится позже.',
                style: theme.textTheme.bodySmall!.copyWith(fontSize: 12.5),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _nameCtrl,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Имя',
                  prefixIcon: Icon(LucideIcons.user, size: 18),
                ),
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _emailCtrl,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  labelText: 'Email',
                  prefixIcon: Icon(LucideIcons.mail, size: 18),
                ),
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
              ),
              const SizedBox(height: 16),
              Text(
                'Роль',
                style: theme.textTheme.bodySmall!.copyWith(fontSize: 12.5),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final role in TeamRole.values)
                    ChoiceChip(
                      label: Text(role.label),
                      selected: _role == role,
                      showCheckmark: false,
                      onSelected: _submitting ||
                              (role == TeamRole.owner && !canAssignOwner)
                          ? null
                          : (_) => setState(() => _role = role),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                _role.description,
                style: theme.textTheme.bodySmall!.copyWith(fontSize: 12.5),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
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
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: const Text('Отмена'),
        ),
        TextButton(
          onPressed: _submitting ? null : _submit,
          child: Text(_submitting ? 'Добавление…' : 'Пригласить'),
        ),
      ],
    );
  }
}
