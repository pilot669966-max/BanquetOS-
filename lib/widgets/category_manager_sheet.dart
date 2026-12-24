import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// Нижняя шторка «Управление категориями» (блюд или продуктов).
/// Добавление без дубликатов, удаление любой категории кроме последней.
/// Перевод связанных блюд/продуктов в оставшуюся категорию выполняет
/// родительский колбэк [onRemove].
class CategoryManagerSheet extends StatefulWidget {
  const CategoryManagerSheet({
    super.key,
    required this.title,
    required this.categories,
    required this.onAdd,
    required this.onRemove,
  });

  final String title;
  final List<String> categories;
  final Future<bool> Function(String category) onAdd;
  final Future<void> Function(String category) onRemove;

  @override
  State<CategoryManagerSheet> createState() => _CategoryManagerSheetState();
}

class _CategoryManagerSheetState extends State<CategoryManagerSheet> {
  final TextEditingController _controller = TextEditingController();
  late List<String> _categories;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _categories = List.of(widget.categories);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    if (_busy) return;
    final value = _controller.text.trim();
    if (value.isEmpty) {
      setState(() => _error = 'Введите название категории');
      return;
    }
    final lower = value.toLowerCase();
    if (_categories.any((c) => c.toLowerCase() == lower)) {
      setState(() => _error = 'Такая категория уже есть');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final success = await widget.onAdd(value);
      if (!mounted) return;
      if (success) {
        setState(() {
          _categories = [..._categories, value];
          _controller.clear();
          _busy = false;
        });
        Navigator.of(context).pop(value);
      } else {
        setState(() {
          _busy = false;
          _error = 'Не удалось добавить категорию';
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Не удалось добавить категорию';
      });
    }
  }

  Future<void> _remove(String category) async {
    if (_busy) return;
    if (_categories.length <= 1) {
      setState(() => _error = 'Нельзя удалить последнюю категорию');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onRemove(category);
      if (!mounted) return;
      setState(() {
        _categories = _categories.where((c) => c != category).toList();
        _busy = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Не удалось удалить категорию';
      });
    }
  }

  /// Подсказка поля добавления зависит от того, чем управляем: блюда или продукты.
  String get _addHint {
    final title = widget.title.toLowerCase();
    if (title.contains('блюд')) return 'Новая категория блюд';
    if (title.contains('продукт')) return 'Новая категория продуктов';
    return 'Новая категория';
  }

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    final viewInsets = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: viewInsets),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.72,
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(LucideIcons.tags, size: 18, color: c.accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        widget.title,
                        style: theme.textTheme.titleMedium!
                            .copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Закрыть',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(LucideIcons.x, size: 18),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('category-add-field'),
                        controller: _controller,
                        textCapitalization: TextCapitalization.sentences,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _add(),
                        onChanged: (_) {
                          if (_error != null) setState(() => _error = null);
                        },
                        decoration: InputDecoration(
                          hintText: _addHint,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 12),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      height: 48,
                      child: ElevatedButton.icon(
                        key: const Key('category-add-button'),
                        style: ElevatedButton.styleFrom(
                          // Глобальная тема задаёт minimumSize с бесконечной
                          // шириной (для кнопок на всю ширину). Внутри Row
                          // ширина не ограничена, поэтому переопределяем её.
                          minimumSize: const Size(0, kMinTouchTarget),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(kRadiusButton),
                          ),
                        ),
                        onPressed: _busy ? null : _add,
                        icon: const Icon(LucideIcons.plus, size: 16),
                        label: const Text('Добавить', style: TextStyle(fontSize: 13)),
                      ),
                    ),
                  ],
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      _error!,
                      style: theme.textTheme.bodySmall!
                          .copyWith(color: c.danger, fontSize: 12.5),
                    ),
                  ),
                const SizedBox(height: 8),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: EdgeInsets.zero,
                    itemCount: _categories.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (context, index) {
                      final category = _categories[index];
                      final canDelete = _categories.length > 1;
                      return Container(
                        padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
                        decoration: cardDecoration(
                          radius: kRadiusButton,
                          context: context,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                category,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium!
                                    .copyWith(fontSize: 14, fontWeight: FontWeight.w600),
                              ),
                            ),
                            IconButton(
                              tooltip: canDelete
                                  ? 'Удалить категорию'
                                  : 'Нельзя удалить последнюю категорию',
                              visualDensity: VisualDensity.compact,
                              icon: Icon(
                                LucideIcons.trash2,
                                size: 17,
                                color: canDelete ? c.danger : c.textSecondary,
                              ),
                              onPressed:
                                  _busy || !canDelete ? null : () => _remove(category),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _categories.length <= 1
                      ? 'Последнюю категорию удалить нельзя.'
                      : 'При удалении блюда и продукты перейдут в первую оставшуюся категорию.',
                  style: theme.textTheme.bodySmall!.copyWith(fontSize: 12),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
