import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/database_service.dart';
import '../../models/order_import_draft.dart';
import '../../models/recipe.dart';
import '../../theme/app_theme.dart';
import '../../utils/dish_recipe_matcher.dart';
import '../../utils/formatters.dart';
import '../../utils/order_import_converter.dart';
import '../../widgets/banquet_pattern_background.dart';
import '../order_form_sheet.dart';
import 'order_import_dish_editor.dart';

/// Экран проверки и редактирования черновика импортированного заказа.
/// Возвращает id сохранённого заказа через `Navigator.pop`.
class OrderImportReviewScreen extends StatefulWidget {
  const OrderImportReviewScreen({super.key, required this.draft});

  final OrderImportDraft draft;

  @override
  State<OrderImportReviewScreen> createState() => _OrderImportReviewScreenState();
}

class _OrderImportReviewScreenState extends State<OrderImportReviewScreen> {
  late final TextEditingController _customerCtrl;
  late final TextEditingController _guestsCtrl;
  late final TextEditingController _commentCtrl;
  late final List<Recipe> _recipes;
  late List<ImportedDishDraft> _dishes;
  DateTime? _date;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    final draft = widget.draft;
    _customerCtrl = TextEditingController(text: draft.customer ?? '');
    _guestsCtrl = TextEditingController(
        text: draft.guestCount != null ? '${draft.guestCount}' : '');
    _commentCtrl = TextEditingController(text: draft.comment);
    _date = draft.eventDate;
    _recipes = DatabaseService.instance.getRecipes();
    // Подставляем рецепты по названию там, где ИИ не указал recipeId.
    _dishes = draft.dishes.map((dish) {
      if (dish.recipeId != null) return dish;
      final match = matchRecipeByName(dish.name, _recipes);
      return match == null ? dish : dish.copyWith(recipeId: match.id);
    }).toList();
  }

  @override
  void dispose() {
    _customerCtrl.dispose(); _guestsCtrl.dispose(); _commentCtrl.dispose();
    super.dispose();
  }

  int get _guestCount => int.tryParse(_guestsCtrl.text.trim()) ?? 0;

  bool _isMatched(ImportedDishDraft dish) {
    final id = dish.recipeId;
    return id != null && _recipes.any((recipe) => recipe.id == id);
  }

  Recipe? _recipeFor(ImportedDishDraft dish) {
    for (final recipe in _recipes) {
      if (recipe.id == dish.recipeId) return recipe;
    }
    return null;
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context, initialDate: _date ?? DateTime.now(),
      firstDate: DateTime(2020), lastDate: DateTime(2100),
      helpText: 'Дата мероприятия',
    );
    if (picked != null && mounted) setState(() => _date = picked);
  }

  Future<void> _openEditor([int? index]) async {
    final result = await showImportDishEditor(
      context,
      initial: index == null ? null : _dishes[index],
      recipes: _recipes,
      guestCount: _guestCount,
    );
    if (result == null || !mounted) return;
    setState(() {
      if (index == null) {
        _dishes.add(result);
      } else {
        _dishes[index] = result;
      }
    });
  }

  Future<void> _submit() async {
    if (_submitting) return;
    if (_dishes.isEmpty) return _showError('Добавьте хотя бы одно блюдо');
    if (_dishes.any((dish) => dish.name.trim().isEmpty)) {
      return _showError('У каждого блюда должно быть название');
    }
    final guestsRaw = _guestsCtrl.text.trim();
    final guests = guestsRaw.isEmpty ? null : int.tryParse(guestsRaw);
    if (guestsRaw.isNotEmpty && (guests == null || guests < 0)) {
      return _showError('Количество гостей: введите целое неотрицательное число');
    }
    setState(() => _submitting = true);
    try {
      final customer = _customerCtrl.text.trim();
      final draft = OrderImportDraft(
        customer: customer.isEmpty ? null : customer,
        guestCount: guests != null && guests > 0 ? guests : null,
        eventDate: _date,
        comment: _commentCtrl.text.trim(),
        dishes: _dishes,
        source: widget.draft.source,
        warnings: widget.draft.warnings,
      );
      final db = DatabaseService.instance;
      final orderDraft = buildOrderDraftFromImport(
        id: newId(), draft: draft, recipes: db.getRecipes(),
        products: db.getProducts(), settings: db.getSettings(),
      );
      final saved = await showOrderFormSheet(context, draft: orderDraft);
      if (!mounted) return;
      if (saved) Navigator.of(context).pop(orderDraft.id);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Widget _box(Widget child) {
    final c = AppThemeColors.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(kRadiusCard),
        border: Border.fromBorderSide(BorderSide(color: c.cardBorder, width: 1)),
      ),
      child: child,
    );
  }

  Widget _notice(String text) {
    final c = AppThemeColors.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: c.accentWarm.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(kRadiusCard),
        border: Border.all(color: c.accentWarm.withValues(alpha: 0.4)),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(LucideIcons.alertTriangle, color: c.accentWarm, size: 20),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: Theme.of(context).textTheme.bodySmall)),
      ]),
    );
  }

  Widget _dishCard(ImportedDishDraft dish, int index, bool matched) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    final details = <String>[
      if (dish.portions != null) '${AppFormats.number(dish.portions!, decimals: 3)} порц.',
      if (dish.pricePerPortion != null) AppFormats.money(dish.pricePerPortion!),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: _box(Material(
        color: Colors.transparent,
        child: ListTile(
          contentPadding: EdgeInsets.zero,
          onTap: () => _openEditor(index),
          title: Text(dish.name, style: theme.textTheme.titleSmall),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (details.isNotEmpty) Text(details.join(' · ')),
              Text(
                matched
                    ? 'Рецепт: ${_recipeFor(dish)?.name ?? ''}'
                    : 'Рецепт не сопоставлен — кастомное блюдо',
                style: TextStyle(
                  color: matched ? c.textSecondary : c.accentWarm,
                  fontSize: 12,
                ),
              ),
              if (dish.note.trim().isNotEmpty)
                Text('Заметка: ${dish.note}', style: theme.textTheme.bodySmall),
            ],
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'Изменить',
                icon: const Icon(LucideIcons.pencil, size: 18),
                onPressed: () => _openEditor(index),
              ),
              IconButton(
                tooltip: 'Удалить',
                icon: const Icon(LucideIcons.trash2, size: 18),
                onPressed: () => setState(() => _dishes.removeAt(index)),
              ),
            ],
          ),
        ),
      )),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final unmatched = _dishes.where((dish) => !_isMatched(dish)).length;
    final warnings = widget.draft.warnings;
    return BanquetPatternBackground(
      child: Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(title: const Text('Проверка заказа')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _box(Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Параметры заказа', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              TextField(
                controller: _customerCtrl,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(labelText: 'Заказчик'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _guestsCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Гостей'),
              ),
              Row(children: [
                Expanded(child: Text(
                  _date == null ? 'Дата не выбрана' : 'Дата: ${AppFormats.date(_date!)}',
                  style: theme.textTheme.bodyMedium,
                )),
                TextButton.icon(
                  onPressed: _pickDate, icon: const Icon(LucideIcons.calendar, size: 18),
                  label: const Text('Выбрать'),
                ),
              ]),
              TextField(
                controller: _commentCtrl,
                maxLines: 2,
                decoration: const InputDecoration(labelText: 'Комментарий'),
              ),
            ],
          )),
          if (warnings.isNotEmpty) ...[
            const SizedBox(height: 16),
            _notice('Предупреждения: ${warnings.join('; ')}'),
          ],
          if (unmatched > 0) ...[
            const SizedBox(height: 16),
            _notice(unmatched == 1
                ? 'Блюдо не сопоставлено с рецептом: выберите рецепт или оставьте кастомным.'
                : 'Не сопоставлено блюд: $unmatched. Выберите рецепт или оставьте кастомными.'),
          ],
          const SizedBox(height: 16),
          Row(children: [
            Expanded(
              child: Text('Блюда (${_dishes.length})', style: theme.textTheme.titleMedium),
            ),
            TextButton.icon(
              onPressed: () => _openEditor(),
              icon: const Icon(LucideIcons.plus, size: 18),
              label: const Text('Добавить'),
            ),
          ]),
          if (_dishes.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text('Список блюд пуст — добавьте блюдо вручную.',
                  style: theme.textTheme.bodySmall),
            )
          else
            for (var i = 0; i < _dishes.length; i++)
              _dishCard(_dishes[i], i, _isMatched(_dishes[i])),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: ElevatedButton.icon(
            onPressed: _submitting ? null : _submit,
            icon: _submitting
                ? const SizedBox(
                    width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(LucideIcons.check, size: 18),
            label: const Text('Оформить заказ'),
          ),
        ),
      ),
      ),
    );
  }
}
