import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';
import '../../utils/formatters.dart';
import '../../utils/quick_estimate.dart';

/// Строка сметы: название блюда, порции, цена за порцию и сумма позиции.
class QuickEstimateLineTile extends StatefulWidget {
  const QuickEstimateLineTile({
    super.key,
    required this.line,
    required this.onPortionsChanged,
    required this.onPriceChanged,
  });

  final QuickEstimateLine line;
  final ValueChanged<double> onPortionsChanged;
  final ValueChanged<double> onPriceChanged;

  @override
  State<QuickEstimateLineTile> createState() => _QuickEstimateLineTileState();
}

class _QuickEstimateLineTileState extends State<QuickEstimateLineTile> {
  late final TextEditingController _portionsCtrl;
  late final TextEditingController _priceCtrl;
  late final FocusNode _portionsFocus;
  late final FocusNode _priceFocus;
  late double _lastPortions;
  late double _lastPrice;

  @override
  void initState() {
    super.initState();
    _lastPortions = widget.line.portions;
    _lastPrice = widget.line.pricePerPortion;
    _portionsCtrl = TextEditingController(text: _format(_lastPortions));
    _priceCtrl = TextEditingController(text: _format(_lastPrice));
    _portionsFocus = FocusNode()..addListener(_onFocusChanged);
    _priceFocus = FocusNode()..addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(covariant QuickEstimateLineTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.line.portions != _lastPortions) {
      _lastPortions = widget.line.portions;
      _setIfChanged(_portionsCtrl, _lastPortions);
    }
    if (widget.line.pricePerPortion != _lastPrice) {
      _lastPrice = widget.line.pricePerPortion;
      _setIfChanged(_priceCtrl, _lastPrice);
    }
  }

  @override
  void dispose() {
    _portionsFocus.removeListener(_onFocusChanged);
    _priceFocus.removeListener(_onFocusChanged);
    _portionsFocus.dispose();
    _priceFocus.dispose();
    _portionsCtrl.dispose();
    _priceCtrl.dispose();
    super.dispose();
  }

  static String _format(double value) => AppFormats.number(value, decimals: 2);

  /// Обновляет поле только при внешнем изменении, не сбивая ввод пользователя.
  void _setIfChanged(TextEditingController controller, double value) {
    final current = parseDecimal(controller.text);
    if (current == null || (current - value).abs() > 1e-9) {
      controller.text = _format(value);
    }
  }

  void _onFocusChanged() {
    if (!_portionsFocus.hasFocus) {
      _portionsCtrl.text = _format(widget.line.portions);
    }
    if (!_priceFocus.hasFocus) {
      _priceCtrl.text = _format(widget.line.pricePerPortion);
    }
  }

  void _onPortionsChanged(String raw) {
    final value = parseDecimal(raw);
    if (value == null || value < 0) return;
    if ((value - _lastPortions).abs() < 1e-9) return;
    _lastPortions = value;
    widget.onPortionsChanged(value);
  }

  void _onPriceChanged(String raw) {
    final value = parseDecimal(raw);
    if (value == null || value < 0) return;
    if ((value - _lastPrice).abs() < 1e-9) return;
    _lastPrice = value;
    widget.onPriceChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    final line = widget.line;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(context: context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            line.dishName,
            style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: c.accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(kRadiusBadge),
                ),
                child: Text(
                  line.category,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                'Выход: ${AppFormats.grams(line.yieldGrams)}',
                style: theme.textTheme.bodySmall?.copyWith(color: c.textSecondary),
              ),
              Text(
                'Себестоимость: ${AppFormats.money(line.costPerPortion)}',
                style: theme.textTheme.bodySmall?.copyWith(color: c.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _NumberField(
                  controller: _portionsCtrl,
                  focusNode: _portionsFocus,
                  label: 'Порции',
                  onChanged: _onPortionsChanged,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: _NumberField(
                  controller: _priceCtrl,
                  focusNode: _priceFocus,
                  label: 'Цена за порцию, BYN',
                  onChanged: _onPriceChanged,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: Text(
              'Сумма: ${AppFormats.money(line.lineTotal)}',
              style: AppTheme.number(theme.textTheme.bodyMedium!, bold: true),
            ),
          ),
        ],
      ),
    );
  }
}

class _NumberField extends StatelessWidget {
  const _NumberField({
    required this.controller,
    required this.focusNode,
    required this.label,
    required this.onChanged,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String label;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      focusNode: focusNode,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      textInputAction: TextInputAction.done,
      decoration: InputDecoration(labelText: label, isDense: true),
      onChanged: onChanged,
    );
  }
}

/// Карточка итогов сметы: себестоимость, выручка, маржа, фудкост и вес.
class QuickEstimateSummaryCard extends StatelessWidget {
  const QuickEstimateSummaryCard({super.key, required this.lines});

  final List<QuickEstimateLine> lines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final summary = QuickEstimateSummary(lines: lines);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(context: context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Итоги сметы',
            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 16),
          _row(context, 'Себестоимость', AppFormats.money(summary.totalCost)),
          const SizedBox(height: 8),
          _row(context, 'Сумма для клиента', AppFormats.money(summary.totalRevenue), emphasize: true),
          const SizedBox(height: 8),
          _row(context, 'Маржа', AppFormats.money(summary.margin)),
          const SizedBox(height: 8),
          _row(context, 'Фудкост', AppFormats.percent(summary.foodCostPercent)),
          const SizedBox(height: 8),
          _row(context, 'Вес', AppFormats.kg(summary.totalWeightKg)),
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context,
    String label,
    String value, {
    bool emphasize = false,
  }) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(label, style: theme.textTheme.bodyMedium?.copyWith(color: c.textSecondary)),
        ),
        Text(
          value,
          style: emphasize
              ? AppTheme.total(context)
              : AppTheme.number(theme.textTheme.bodyMedium!),
        ),
      ],
    );
  }
}

/// Пустое состояние калькулятора сметы.
class QuickEstimateEmptyMessage extends StatelessWidget {
  const QuickEstimateEmptyMessage({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 40, color: c.textSecondary),
          const SizedBox(height: 16),
          Text(title, textAlign: TextAlign.center, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(subtitle, textAlign: TextAlign.center, style: theme.textTheme.bodySmall?.copyWith(color: c.textSecondary)),
        ],
      ),
    );
  }
}
