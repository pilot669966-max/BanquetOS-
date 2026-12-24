import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../models/banquet_order.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';

/// Блок непищевых расходов и логистики в смете заказа:
/// список позиций, добавление, редактирование и удаление.
class OrderExtraExpensesSection extends StatelessWidget {
  const OrderExtraExpensesSection({
    super.key,
    required this.order,
    required this.onAdd,
    required this.onEdit,
    required this.onDelete,
  });

  final BanquetOrder order;
  final VoidCallback onAdd;
  final ValueChanged<OrderExtraExpense> onEdit;
  final ValueChanged<OrderExtraExpense> onDelete;

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: cardDecoration(context: context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(LucideIcons.receipt, size: 18, color: c.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Расходы и логистика',
                  style: theme.textTheme.titleSmall,
                ),
              ),
              TextButton.icon(
                // В теме у TextButton минимальная ширина во весь экран —
                // внутри Row переопределяем, иначе кнопка получает
                // бесконечную ширину и ломает раскладку.
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, kMinTouchTarget),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                onPressed: onAdd,
                icon: const Icon(LucideIcons.plus, size: 16),
                label: const Text('Добавить'),
              ),
            ],
          ),
          if (order.extraExpenses.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                'Персонал, доставка, аренда посуды и расходники не добавлены.',
                style: theme.textTheme.bodySmall,
              ),
            )
          else
            for (final expense in order.extraExpenses) ...[
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            expense.title.trim().isEmpty
                                ? 'Без названия'
                                : expense.title.trim(),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium!.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${expense.category.label} · себестоимость '
                            '${AppFormats.money(expense.costPrice)}',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      AppFormats.money(expense.clientPrice),
                      style: AppTheme.number(
                        theme.textTheme.bodyMedium!,
                        bold: true,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Изменить расход',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => onEdit(expense),
                      icon: const Icon(LucideIcons.pencil, size: 16),
                    ),
                    IconButton(
                      tooltip: 'Удалить расход',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => onDelete(expense),
                      icon: Icon(
                        LucideIcons.trash2,
                        size: 16,
                        color: c.danger,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          if (order.extraExpenses.isNotEmpty) ...[
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Divider(height: 1),
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Расходы для клиента',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                Text(
                  AppFormats.money(order.extraExpensesClientTotal),
                  style: AppTheme.number(theme.textTheme.bodyMedium!, bold: true),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Форма добавления/редактирования непищевого расхода заказа.
Future<OrderExtraExpense?> showOrderExtraExpenseSheet(
  BuildContext context, {
  OrderExtraExpense? expense,
}) async {
  return showModalBottomSheet<OrderExtraExpense>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => _ExtraExpenseSheet(expense: expense),
  );
}

class _ExtraExpenseSheet extends StatefulWidget {
  const _ExtraExpenseSheet({this.expense});

  final OrderExtraExpense? expense;

  @override
  State<_ExtraExpenseSheet> createState() => _ExtraExpenseSheetState();
}

class _ExtraExpenseSheetState extends State<_ExtraExpenseSheet> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _costCtrl;
  late final TextEditingController _clientCtrl;
  late OrderExtraExpenseCategory _category;
  String? _error;

  @override
  void initState() {
    super.initState();
    final expense = widget.expense;
    _titleCtrl = TextEditingController(text: expense?.title ?? '');
    _costCtrl = TextEditingController(
      text: expense != null && expense.costPrice > 0
          ? AppFormats.number(expense.costPrice, decimals: 2)
          : '',
    );
    _clientCtrl = TextEditingController(
      text: expense != null && expense.clientPrice > 0
          ? AppFormats.number(expense.clientPrice, decimals: 2)
          : '',
    );
    _category = expense?.category ?? OrderExtraExpenseCategory.staff;
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _costCtrl.dispose();
    _clientCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final title = _titleCtrl.text.trim();
    if (title.isEmpty) {
      setState(() => _error = 'Укажите название расхода');
      return;
    }
    final cost = parseDecimal(_costCtrl.text) ?? 0;
    final client = parseDecimal(_clientCtrl.text) ?? 0;
    if (cost < 0 || client < 0) {
      setState(() => _error = 'Суммы не могут быть отрицательными');
      return;
    }
    final existing = widget.expense;
    final result = existing == null
        ? OrderExtraExpense(
            id: newId(),
            title: title,
            category: _category,
            costPrice: cost,
            clientPrice: client,
          )
        : existing.copyWith(
            title: title,
            category: _category,
            costPrice: cost,
            clientPrice: client,
          );
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isNew = widget.expense == null;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isNew ? 'Новый расход' : 'Изменить расход',
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _titleCtrl,
                autofocus: isNew,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: 'Название',
                  hintText: 'Например: официанты 2 чел.',
                  errorText: _error,
                ),
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<OrderExtraExpenseCategory>(
                initialValue: _category,
                decoration: const InputDecoration(labelText: 'Категория'),
                items: [
                  for (final category in OrderExtraExpenseCategory.values)
                    DropdownMenuItem(
                      value: category,
                      child: Text(category.label),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _category = value);
                },
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _costCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Себестоимость, BYN',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _clientCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Цена для клиента, BYN',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _submit,
                  child: Text(isNew ? 'Добавить расход' : 'Сохранить'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
