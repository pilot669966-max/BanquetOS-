import 'dart:async';

import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../models/inventory_item.dart';
import '../models/stock_movement.dart';
import '../services/role_service.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import 'warehouse/stock_movement_controls.dart';
import 'warehouse/warehouse_controls.dart';

/// Открывает шторку создания прихода/расхода/списания по позиции склада.
/// Возвращает `true`, если движение сохранено.
Future<bool?> showStockMovementSheet(
  BuildContext context, {
  required InventoryItem item,
  StockMovementType initialType = StockMovementType.income,
}) {
  final c = AppThemeColors.of(context);
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: c.card,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(kRadiusCard)),
    ),
    builder: (_) => StockMovementSheet(item: item, initialType: initialType),
  );
}

/// Шторка движения по складу с выбором типа и валидацией количества.
class StockMovementSheet extends StatefulWidget {
  const StockMovementSheet({
    super.key,
    required this.item,
    this.initialType = StockMovementType.income,
  });

  final InventoryItem item;
  final StockMovementType initialType;

  @override
  State<StockMovementSheet> createState() => _StockMovementSheetState();
}

class _StockMovementSheetState extends State<StockMovementSheet> {
  final TextEditingController _quantityController = TextEditingController();
  final TextEditingController _commentController = TextEditingController();
  final TextEditingController _supplierController = TextEditingController();

  late StockMovementType _type;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _type = widget.initialType;
    unawaited(RoleService.instance.init());
  }

  bool get _canEdit => RoleService.instance.canEditWarehouse;

  @override
  void dispose() {
    _quantityController.dispose();
    _commentController.dispose();
    _supplierController.dispose();
    super.dispose();
  }

  String get _unitLabel => widget.item.unit.label;

  String _quantityError(double available) {
    return 'Недостаточно остатка: доступно '
        '${AppFormats.number(available)} $_unitLabel.';
  }

  Future<void> _submit() async {
    if (_saving) return;
    if (!_canEdit) {
      setState(() => _error = 'Недостаточно прав для изменения склада');
      return;
    }
    final quantity = parseDecimal(_quantityController.text);
    if (quantity == null) {
      setState(() => _error = 'Введите количество числом, например 1,5');
      return;
    }
    if (quantity <= 0) {
      setState(() => _error = 'Количество должно быть больше нуля');
      return;
    }
    final available = widget.item.quantity;
    final isOutgoing = _type == StockMovementType.expense ||
        _type == StockMovementType.writeOff;
    if (isOutgoing && quantity > available + 1e-9) {
      setState(() => _error = _quantityError(available));
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    final comment = _commentController.text.trim();
    final supplier = _supplierController.text.trim();
    final movement = StockMovement(
      itemId: widget.item.id,
      type: _type,
      quantity: quantity,
      unit: widget.item.unit,
      comment: comment.isEmpty ? null : comment,
      supplier:
          _type == StockMovementType.income && supplier.isNotEmpty ? supplier : null,
    );

    try {
      await DatabaseService.instance.saveStockMovement(movement);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on InsufficientStockException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = _quantityError(e.available);
      });
    } on ArgumentError {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Некорректное количество движения';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Не удалось сохранить движение. Попробуйте ещё раз.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: RoleService.instance,
      builder: (context, _) => _buildSheet(context),
    );
  }

  Widget _buildSheet(BuildContext context) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    final canEdit = _canEdit;
    final viewInsets = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: viewInsets),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.86,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                MovementSheetHeader(
                  onClose: _saving
                      ? null
                      : () => Navigator.of(context).pop(false),
                ),
                if (!canEdit) ...[
                  const SizedBox(height: 8),
                  const WarehouseReadOnlyNotice(
                    message:
                        'Недостаточно прав для изменения склада — '
                        'сохранить движение нельзя.',
                    padding: EdgeInsets.all(12),
                    iconSize: 18,
                  ),
                ],
                const SizedBox(height: 8),
                MovementItemCard(item: widget.item),
                const SizedBox(height: 12),
                MovementTypeSelector(
                  selected: _type,
                  enabled: !_saving && canEdit,
                  onChanged: (type) => setState(() {
                    _type = type;
                    _error = null;
                  }),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('stock-movement-quantity'),
                  controller: _quantityController,
                  enabled: canEdit && !_saving,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  textInputAction: TextInputAction.next,
                  onChanged: (_) {
                    if (_error != null) setState(() => _error = null);
                  },
                  decoration: InputDecoration(
                    labelText: 'Количество, $_unitLabel',
                    hintText: 'Например, 1,5',
                    prefixIcon: const Icon(LucideIcons.scale, size: 18),
                  ),
                ),
                const SizedBox(height: 8),
                if (_type == StockMovementType.income) ...[
                  TextField(
                    key: const Key('stock-movement-supplier'),
                    controller: _supplierController,
                    enabled: canEdit && !_saving,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'Поставщик (необязательно)',
                      prefixIcon: Icon(LucideIcons.truck, size: 18),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                TextField(
                  key: const Key('stock-movement-comment'),
                  controller: _commentController,
                  enabled: canEdit && !_saving,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _submit(),
                  decoration: const InputDecoration(
                    labelText: 'Комментарий (необязательно)',
                    prefixIcon: Icon(LucideIcons.messageSquare, size: 18),
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      _error!,
                      key: const Key('stock-movement-error'),
                      style: theme.textTheme.bodySmall!
                          .copyWith(color: c.danger, fontSize: 12.5),
                    ),
                  ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _saving
                            ? null
                            : () => Navigator.of(context).pop(false),
                        child: const Text('Отмена'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ElevatedButton.icon(
                        key: const Key('stock-movement-submit'),
                        onPressed: _saving || !canEdit ? null : _submit,
                        icon: _saving
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(LucideIcons.check, size: 18),
                        label: Text(_saving ? 'Сохранение…' : 'Сохранить'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
