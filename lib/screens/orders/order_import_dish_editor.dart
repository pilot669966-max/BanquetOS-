import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/order_import_draft.dart';
import '../../models/recipe.dart';
import '../../theme/app_theme.dart';
import '../../utils/formatters.dart';

const _sheetShape = RoundedRectangleBorder(
  borderRadius: BorderRadius.vertical(top: Radius.circular(kRadiusCard)),
);

/// Нижний лист редактирования блюда импортированного заказа.
/// Возвращает обновлённый черновик блюда или null при отмене.
Future<ImportedDishDraft?> showImportDishEditor(
  BuildContext context, {
  ImportedDishDraft? initial,
  required List<Recipe> recipes,
  required int guestCount,
}) {
  final c = AppThemeColors.of(context);
  return showModalBottomSheet<ImportedDishDraft>(
    context: context,
    isScrollControlled: true,
    backgroundColor: c.card,
    shape: _sheetShape,
    builder: (ctx) => _ImportDishEditor(
      initial: initial,
      recipes: recipes,
      guestCount: guestCount,
    ),
  );
}

class _ImportDishEditor extends StatefulWidget {
  const _ImportDishEditor({
    this.initial,
    required this.recipes,
    required this.guestCount,
  });

  final ImportedDishDraft? initial;
  final List<Recipe> recipes;
  final int guestCount;

  @override
  State<_ImportDishEditor> createState() => _ImportDishEditorState();
}

class _ImportDishEditorState extends State<_ImportDishEditor> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _portionsCtrl;
  late final TextEditingController _priceCtrl;
  late final TextEditingController _noteCtrl;
  String? _recipeId;
  double? _yieldGrams;
  String? _error;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _nameCtrl = TextEditingController(text: initial?.name ?? '');
    final portions = initial?.portions;
    _portionsCtrl = TextEditingController(
      text: portions != null
          ? AppFormats.number(portions, decimals: 3)
          : (widget.guestCount > 0 ? '${widget.guestCount}' : ''),
    );
    final price = initial?.pricePerPortion;
    _priceCtrl = TextEditingController(
      text: price != null ? AppFormats.number(price) : '',
    );
    _noteCtrl = TextEditingController(text: initial?.note ?? '');
    _yieldGrams = initial?.yieldGrams;
    final initialId = initial?.recipeId;
    _recipeId = initialId != null &&
            widget.recipes.any((recipe) => recipe.id == initialId)
        ? initialId
        : null;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _portionsCtrl.dispose();
    _priceCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Recipe? get _selectedRecipe {
    final id = _recipeId;
    if (id == null) return null;
    for (final recipe in widget.recipes) {
      if (recipe.id == id) return recipe;
    }
    return null;
  }

  Future<void> _pickRecipe() async {
    final c = AppThemeColors.of(context);
    final selected = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: c.card,
      shape: _sheetShape,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text('Выберите рецепт', style: Theme.of(ctx).textTheme.titleMedium),
            ),
            ListTile(
              title: const Text('Без рецепта (кастомное блюдо)'),
              trailing: _recipeId == null
                  ? Icon(LucideIcons.check, color: c.accent)
                  : null,
              onTap: () => Navigator.of(ctx).pop(''),
            ),
            if (widget.recipes.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('В справочнике пока нет рецептов.'),
              ),
            for (final recipe in widget.recipes)
              ListTile(
                title: Text(recipe.name),
                subtitle: recipe.salePrice > 0
                    ? Text(AppFormats.money(recipe.salePrice))
                    : null,
                trailing: recipe.id == _recipeId
                    ? Icon(LucideIcons.check, color: c.accent)
                    : null,
                onTap: () => Navigator.of(ctx).pop(recipe.id),
              ),
          ],
        ),
      ),
    );
    if (selected == null || !mounted) return;
    if (selected.isEmpty) {
      setState(() {
        _recipeId = null;
        _error = null;
      });
      return;
    }
    Recipe? picked;
    for (final recipe in widget.recipes) {
      if (recipe.id == selected) {
        picked = recipe;
        break;
      }
    }
    if (picked == null) return;
    final recipe = picked;
    setState(() {
      _recipeId = recipe.id;
      _yieldGrams = recipe.outputWeightGrams;
      if (_nameCtrl.text.trim().isEmpty) _nameCtrl.text = recipe.name;
      if (recipe.salePrice > 0) {
        _priceCtrl.text = AppFormats.number(recipe.salePrice);
      }
      _error = null;
    });
  }

  void _save() {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Укажите название блюда');
      return;
    }
    final portionsRaw = _portionsCtrl.text.trim();
    final portions = portionsRaw.isEmpty ? null : parseDecimal(portionsRaw);
    if (portionsRaw.isNotEmpty && (portions == null || portions < 0)) {
      setState(() => _error = 'Порции: введите неотрицательное число');
      return;
    }
    final priceRaw = _priceCtrl.text.trim();
    final price = priceRaw.isEmpty ? null : parseDecimal(priceRaw);
    if (priceRaw.isNotEmpty && (price == null || price < 0)) {
      setState(() => _error = 'Цена: введите неотрицательное число');
      return;
    }
    Navigator.of(context).pop(ImportedDishDraft(
      id: widget.initial?.id,
      name: name,
      recipeId: _recipeId,
      portions: portions != null && portions > 0 ? portions : null,
      pricePerPortion: price,
      yieldGrams: _yieldGrams != null && _yieldGrams! > 0 ? _yieldGrams : null,
      note: _noteCtrl.text.trim(),
    ));
  }

  Widget _numberField(TextEditingController ctrl, String label) {
    return TextField(
      controller: ctrl,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(labelText: label),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    final selected = _selectedRecipe;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.initial == null ? 'Новое блюдо' : 'Редактирование блюда',
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: 'Закрыть',
                  icon: const Icon(LucideIcons.x),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _nameCtrl,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(labelText: 'Название блюда'),
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: _pickRecipe,
              icon: const Icon(LucideIcons.search, size: 18),
              label: Text(
                selected?.name ?? 'Без рецепта (кастомное блюдо)',
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (selected != null)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Выход: ${AppFormats.grams(selected.outputWeightGrams)}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _recipeId = null),
                    child: const Text('Без рецепта'),
                  ),
                ],
              ),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _numberField(_portionsCtrl, 'Порции')),
                const SizedBox(width: 8),
                Expanded(child: _numberField(_priceCtrl, 'Цена/порция, BYN')),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _noteCtrl,
              maxLines: 2,
              decoration: const InputDecoration(labelText: 'Заметка'),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  style: TextStyle(color: c.danger),
                ),
              ),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: _save,
              icon: const Icon(LucideIcons.check, size: 18),
              label: const Text('Сохранить блюдо'),
            ),
          ],
        ),
      ),
    );
  }
}
