import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../models/banquet_order.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';

/// Создаёт копию заказа с новым id, датой, числом гостей и статусом
/// «Новый». Кухонный чек-лист заготовок в копию не переносится.
BanquetOrder buildDuplicateOrder(
  BanquetOrder source, {
  required DateTime eventDate,
  required int guestCount,
  DateTime? now,
}) {
  final stamp = now ?? DateTime.now();
  return source.copyWith(
    id: newId(),
    eventDate: eventDate,
    guestCount: guestCount,
    status: OrderStatus.newOrder,
    dishes: [
      for (final dish in source.dishes)
        OrderDish(
          recipeId: dish.recipeId,
          dishName: dish.dishName,
          yieldGrams: dish.yieldGrams,
          portions: dish.portions,
          pricePerPortion: dish.pricePerPortion,
          note: dish.note,
        ),
    ],
    extraExpenses: [for (final expense in source.extraExpenses) expense.copyWith()],
    completedPrepItemIds: const [],
    createdAt: stamp,
  );
}

/// Шит «Повторить банкет»: запрашивает новую дату и число гостей,
/// сохраняет копию через [DatabaseService.saveOrder].
/// Возвращает сохранённую копию или null при отмене.
Future<BanquetOrder?> showDuplicateOrderSheet(
  BuildContext context, {
  required BanquetOrder source,
}) {
  return showModalBottomSheet<BanquetOrder>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => _DuplicateOrderSheet(source: source),
  );
}

class _DuplicateOrderSheet extends StatefulWidget {
  const _DuplicateOrderSheet({required this.source});

  final BanquetOrder source;

  @override
  State<_DuplicateOrderSheet> createState() => _DuplicateOrderSheetState();
}

class _DuplicateOrderSheetState extends State<_DuplicateOrderSheet> {
  late final TextEditingController _guestsCtrl;
  DateTime? _date;
  String? _dateError;
  String? _guestsError;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final initialGuests = widget.source.guestCount;
    _guestsCtrl = TextEditingController(
      text: initialGuests > 0 ? '$initialGuests' : '',
    );
  }

  @override
  void dispose() {
    _guestsCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _date ?? now,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _date = DateTime(picked.year, picked.month, picked.day);
      _dateError = null;
    });
  }

  Future<void> _submit() async {
    if (_saving) return;
    final guests = int.tryParse(_guestsCtrl.text.trim());
    final date = _date;
    String? dateError;
    String? guestsError;
    if (date == null) dateError = 'Выберите дату мероприятия';
    if (guests == null || guests <= 0 || guests > 100000) {
      guestsError = 'Укажите корректное число гостей';
    }
    if (dateError != null || guestsError != null) {
      setState(() {
        _dateError = dateError;
        _guestsError = guestsError;
      });
      return;
    }
    setState(() => _saving = true);
    try {
      final copy = buildDuplicateOrder(
        widget.source,
        eventDate: date!,
        guestCount: guests!,
      );
      await DatabaseService.instance.saveOrder(copy);
      if (mounted) Navigator.of(context).pop(copy);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось сохранить копию заказа')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    final source = widget.source;
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Повторить банкет', style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              'Копия заказа «${source.customer.isEmpty ? 'Без заказчика' : source.customer}» '
              'с блюдами и допрасходами. Укажите новую дату и число гостей.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            InkWell(
              borderRadius: BorderRadius.circular(kRadiusButton),
              onTap: _saving ? null : _pickDate,
              child: InputDecorator(
                decoration: InputDecoration(
                  labelText: 'Дата мероприятия',
                  errorText: _dateError,
                  prefixIcon: const Icon(LucideIcons.calendar, size: 18),
                ),
                child: Text(
                  _date == null
                      ? 'Выберите дату'
                      : AppFormats.date(_date!),
                  style: _date == null
                      ? theme.textTheme.bodyMedium
                          ?.copyWith(color: c.textSecondary)
                      : theme.textTheme.bodyMedium,
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _guestsCtrl,
              enabled: !_saving,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.done,
              onChanged: (_) {
                if (_guestsError != null) setState(() => _guestsError = null);
              },
              decoration: InputDecoration(
                labelText: 'Число гостей',
                errorText: _guestsError,
                prefixIcon: const Icon(LucideIcons.users, size: 18),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed:
                        _saving ? null : () => Navigator.of(context).pop(),
                    child: const Text('Отмена'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: ElevatedButton.icon(
                    onPressed: _saving ? null : _submit,
                    icon: const Icon(LucideIcons.copy, size: 18),
                    label: Text(_saving ? 'Сохранение…' : 'Создать копию'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
