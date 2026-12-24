import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../models/menu_template.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/banquet_pattern_background.dart';
import '../widgets/empty_state_cta.dart';
import 'estimates/quick_estimate_screen.dart';
import 'widgets/menu_template_card.dart';

/// Управление шаблонами банкетных меню: просмотр, переименование, удаление.
class MenuTemplatesScreen extends StatelessWidget {
  const MenuTemplatesScreen({super.key});

  Future<void> _rename(BuildContext context, MenuTemplate template) async {
    final result = await showDialog<({String name, String tag})>(
      context: context,
      builder: (_) => _TemplateEditDialog(
        title: 'Редактировать шаблон',
        initialName: template.name,
        initialTag: template.tag,
      ),
    );
    if (result == null) return;
    final updated = template.copyWith(name: result.name, tag: result.tag);
    try {
      await DatabaseService.instance.saveMenuTemplate(updated);
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось сохранить шаблон')),
      );
    }
  }

  Future<void> _create(BuildContext context) async {
    final result = await showDialog<({String name, String tag})>(
      context: context,
      builder: (_) => _TemplateEditDialog(
        title: 'Новый шаблон',
        initialName: '',
        initialTag: kMenuTemplateTags.first,
      ),
    );
    if (result == null) return;
    final template = MenuTemplate(
      id: newId(),
      name: result.name,
      tag: result.tag,
    );
    try {
      await DatabaseService.instance.saveMenuTemplate(template);
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось сохранить шаблон')),
      );
    }
  }

  Future<void> _delete(BuildContext context, MenuTemplate template) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final c = AppThemeColors.of(ctx);
        return AlertDialog(
          title: const Text('Удалить шаблон?'),
          content: Text('Шаблон «${template.name}» будет удалён.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Отмена'),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: TextButton.styleFrom(foregroundColor: c.danger),
              child: const Text('Удалить'),
            ),
          ],
        );
      },
    );
    if (confirmed != true) return;
    try {
      await DatabaseService.instance.deleteMenuTemplate(template.id);
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось удалить шаблон')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return BanquetPatternBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: const Text('Шаблоны меню'),
          actions: [
            IconButton(
              tooltip: 'Быстрый калькулятор сметы',
              icon: const Icon(LucideIcons.calculator, size: 18),
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const QuickEstimateScreen(),
                  ),
                );
              },
            ),
          ],
        ),
        body: ListenableBuilder(
          listenable: DatabaseService.instance,
          builder: (context, _) {
            final templates = DatabaseService.instance.getMenuTemplates();
            if (templates.isEmpty) {
              return _EmptyTemplates(onCreate: () => _create(context));
            }
            return ListView.separated(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
              itemCount: templates.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final template = templates[index];
                return MenuTemplateCard(
                  template: template,
                  onRename: () => _rename(context, template),
                  onDelete: () => _delete(context, template),
                  onCalculate: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          QuickEstimateScreen(initialTemplateId: template.id),
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _EmptyTemplates extends StatelessWidget {
  const _EmptyTemplates({required this.onCreate});

  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    return EmptyStateCta(
      icon: LucideIcons.layoutTemplate,
      title: 'Шаблонов пока нет',
      message: 'Создайте шаблон меню здесь или сохраните готовый заказ '
          'как шаблон в меню действий заказа.',
      actionLabel: 'Создать шаблон',
      actionIcon: LucideIcons.plus,
      onAction: onCreate,
    );
  }
}

class _TemplateEditDialog extends StatefulWidget {
  const _TemplateEditDialog({
    required this.title,
    required this.initialName,
    required this.initialTag,
  });

  final String title;
  final String initialName;
  final String initialTag;

  @override
  State<_TemplateEditDialog> createState() => _TemplateEditDialogState();
}

class _TemplateEditDialogState extends State<_TemplateEditDialog> {
  late final TextEditingController _nameCtrl;
  late String _tag;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialName);
    _tag = widget.initialTag;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Укажите название шаблона');
      return;
    }
    Navigator.of(context).pop((name: name, tag: _tag));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _nameCtrl,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: 'Название',
              errorText: _error,
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          const SizedBox(height: 12),
          Text('Тег', style: theme.textTheme.bodySmall),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final tag in kMenuTemplateTags)
                ChoiceChip(
                  label: Text(tag),
                  selected: _tag == tag,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _tag = tag),
                ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Отмена'),
        ),
        TextButton(
          onPressed: _submit,
          child: const Text('Сохранить'),
        ),
      ],
    );
  }
}
