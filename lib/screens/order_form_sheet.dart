import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../models/banquet_order.dart';
import '../models/menu_template.dart';
import '../utils/formatters.dart';

/// Форма параметров заказа (bottom-sheet): заказчик, кол-во гостей, дата,
/// статус, процент/сумма предоплаты. Возвращает true, если заказ сохранён.
Future<bool> showOrderFormSheet(
  BuildContext context, {
  BanquetOrder? order,
  BanquetOrder? draft,
}) async {
  assert(order == null || draft == null);
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => _OrderFormSheet(order: order, draft: draft),
  );
  return result ?? false;
}

class _OrderFormSheet extends StatefulWidget {
  const _OrderFormSheet({this.order, this.draft})
      : assert(order == null || draft == null);

  final BanquetOrder? order;
  final BanquetOrder? draft;

  @override
  State<_OrderFormSheet> createState() => _OrderFormSheetState();
}

class _OrderFormSheetState extends State<_OrderFormSheet> {
  late final TextEditingController _customerCtrl;
  late final TextEditingController _guestsCtrl;
  late final TextEditingController _dateCtrl;
  late final TextEditingController _percentCtrl;
  late final TextEditingController _amountCtrl;
  late DateTime _date;
  late OrderStatus _status;
  String? _error;
  String? _guestsError;
  bool _saving = false;
  List<MenuTemplate> _templates = const [];
  String? _selectedTemplateId;
  bool _rescalePortions = true;

  @override
  void initState() {
    super.initState();
    final order = widget.order ?? widget.draft;
    _customerCtrl = TextEditingController(text: order?.customer ?? '');
    _guestsCtrl = TextEditingController(
      text: order != null && order.guestCount > 0 ? '${order.guestCount}' : '',
    );
    _date = order?.eventDate ?? DateTime.now();
    _dateCtrl = TextEditingController(text: AppFormats.date(_date));
    _status = order?.status ?? OrderStatus.newOrder;
    _percentCtrl = TextEditingController(
      text: order != null && order.prepaymentPercent > 0
          ? AppFormats.number(order.prepaymentPercent)
          : '',
    );
    _amountCtrl = TextEditingController(
      text: order != null && order.prepaymentAmount > 0
          ? AppFormats.number(order.prepaymentAmount)
          : '',
    );
    final draftHasDishes =
        widget.draft != null && widget.draft!.dishes.isNotEmpty;
    if (widget.order == null && !draftHasDishes) {
      _templates = DatabaseService.instance.getMenuTemplates();
    }
  }

  MenuTemplate? get _selectedTemplate {
    final id = _selectedTemplateId;
    if (id == null) return null;
    for (final template in _templates) {
      if (template.id == id) return template;
    }
    return null;
  }

  int get _guestsCount => int.tryParse(_guestsCtrl.text.trim()) ?? 0;

  /// Коэффициент масштабирования порций; null, если пересчёт невозможен.
  double? _scaleRatio(MenuTemplate template) {
    final guests = _guestsCount;
    if (guests <= 0 || template.baseGuestsCount <= 0) return null;
    return guests / template.baseGuestsCount;
  }

  /// Позиции сметы по шаблону с актуальными выходом и ценой из рецептов.
  List<OrderDish> _dishesFromTemplate(MenuTemplate template, int guests) {
    final recipes = {
      for (final recipe in DatabaseService.instance.getRecipes()) recipe.id: recipe,
    };
    final ratio = (guests > 0 && template.baseGuestsCount > 0)
        ? guests / template.baseGuestsCount
        : null;
    final dishes = <OrderDish>[];
    for (final item in template.items) {
      final recipe = recipes[item.recipeId];
      if (recipe == null) continue;
      // Дробные порции сохраняются без округления и минимума 1.
      final portions = _rescalePortions && ratio != null
          ? item.basePortions * ratio
          : item.basePortions;
      dishes.add(
        OrderDish(
          recipeId: recipe.id,
          dishName: recipe.name,
          yieldGrams: recipe.outputWeightGrams,
          portions: portions,
          pricePerPortion: recipe.salePrice,
        ),
      );
    }
    return dishes;
  }

  @override
  void dispose() {
    _customerCtrl.dispose();
    _guestsCtrl.dispose();
    _dateCtrl.dispose();
    _percentCtrl.dispose();
    _amountCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      helpText: 'Дата мероприятия',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _date = picked;
      _dateCtrl.text = AppFormats.date(picked);
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final customer = _customerCtrl.text.trim();
    if (customer.isEmpty) {
      setState(() => _error = 'Укажите заказчика');
      return;
    }
    final guests = int.tryParse(_guestsCtrl.text.trim()) ?? 0;
    if (guests < 1) {
      setState(() => _guestsError = 'Укажите количество гостей (не меньше 1)');
      return;
    }
    final percent = (parseDecimal(_percentCtrl.text) ?? 0).clamp(0.0, 100.0);
    final amount = parseDecimal(_amountCtrl.text) ?? 0;
    final existing = widget.order;
    final draft = widget.draft;
    final template = existing == null ? _selectedTemplate : null;
    final BanquetOrder order;
    if (existing != null) {
      order = existing.copyWith(
        customer: customer,
        guestCount: guests,
        eventDate: _date,
        status: _status,
        prepaymentPercent: percent,
        prepaymentAmount: amount,
      );
    } else if (draft != null) {
      order = draft.copyWith(
        customer: customer,
        guestCount: guests,
        eventDate: _date,
        status: _status,
        prepaymentPercent: percent,
        prepaymentAmount: amount,
        dishes: template == null
            ? null
            : _dishesFromTemplate(template, guests),
      );
    } else {
      order = BanquetOrder(
        id: newId(),
        customer: customer,
        guestCount: guests,
        eventDate: _date,
        status: _status,
        prepaymentPercent: percent,
        prepaymentAmount: amount,
        dishes: template == null
            ? null
            : _dishesFromTemplate(template, guests),
      );
    }
    setState(() => _saving = true);
    try {
      await DatabaseService.instance.saveOrder(order);
      if (!mounted) return;
      FocusManager.instance.primaryFocus?.unfocus();
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Не удалось сохранить заказ';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isNew = widget.order == null;
    final draft = widget.draft;
    final hasDraftDishes = draft != null && draft.dishes.isNotEmpty;
    final selectedTemplate = _selectedTemplate;
    final scaleRatio =
        selectedTemplate == null ? null : _scaleRatio(selectedTemplate);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(isNew ? 'Новый заказ' : 'Параметры заказа', style: theme.textTheme.titleLarge),
            const SizedBox(height: 16),
            TextField(
              controller: _customerCtrl,
              autofocus: isNew,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'Заказчик / организация',
                hintText: 'ООО «БелТехСнаб» (Ковалёв А.В.)',
                errorText: _error,
              ),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _guestsCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: 'Кол-во гостей',
                      errorText: _guestsError,
                    ),
                    onChanged: (_) => setState(() => _guestsError = null),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _dateCtrl,
                    readOnly: true,
                    onTap: _pickDate,
                    decoration: const InputDecoration(
                      labelText: 'Дата',
                      suffixIcon: Icon(LucideIcons.calendar, size: 18),
                    ),
                  ),
                ),
              ],
            ),
            if (isNew && hasDraftDishes) ...[
              const SizedBox(height: 8),
              Text(
                'Блюд: ${draft.dishes.length} · гостей: $_guestsCount',
                style: theme.textTheme.bodyMedium,
              ),
            ],
            if (isNew && !hasDraftDishes && _templates.isNotEmpty) ...[
              const SizedBox(height: 8),
              DropdownButtonFormField<String?>(
                initialValue: _selectedTemplateId,
                decoration: const InputDecoration(
                  labelText: 'Заполнить из шаблона (необязательно)',
                ),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('Не использовать'),
                  ),
                  for (final template in _templates)
                    DropdownMenuItem<String?>(
                      value: template.id,
                      child: Text(
                        '${template.name} (${template.tag}, '
                        '${template.items.length} блюд)',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (value) =>
                    setState(() => _selectedTemplateId = value),
              ),
              if (selectedTemplate != null) ...[
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(
                    'Пересчитать порции под $_guestsCount гостей',
                    style: theme.textTheme.bodyMedium,
                  ),
                  subtitle: Text(
                    _rescalePortions
                        ? (scaleRatio != null
                            ? 'Порции будут умножены на '
                                '${scaleRatio.toStringAsFixed(2)}'
                            : 'Укажите гостей и базовое число гостей '
                                'шаблона для пересчёта')
                        : 'Порции останутся как в шаблоне',
                    style: theme.textTheme.bodySmall,
                  ),
                  value: _rescalePortions,
                  onChanged: (value) =>
                      setState(() => _rescalePortions = value),
                ),
              ],
            ],
            const SizedBox(height: 8),
            DropdownButtonFormField<OrderStatus>(
              initialValue: _status,
              decoration: const InputDecoration(labelText: 'Статус'),
              items: [
                for (final status in OrderStatus.values)
                  DropdownMenuItem(value: status, child: Text(status.label)),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _status = value);
              },
            ),
            if (_status == OrderStatus.prepayment) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _percentCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Предоплата, %'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _amountCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Сумма, BYN (опц.)'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Если указана фиксированная сумма, она имеет приоритет над процентом.',
                style: theme.textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving
                    ? 'Сохранение…'
                    : (isNew ? 'Создать заказ' : 'Сохранить изменения')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
