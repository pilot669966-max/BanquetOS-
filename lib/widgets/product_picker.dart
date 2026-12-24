import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../models/product.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';

/// Результат выбора в пикере продукта: существующий продукт или «Создать новый».
class ProductPickerResult {
  const ProductPickerResult.selected(Product this.product) : createNew = false;

  const ProductPickerResult.createNew()
      : product = null,
        createNew = true;

  final Product? product;
  final bool createNew;
}

/// BottomSheet выбора продукта из базы «Продукты» с живым поиском.
/// [quickNames] — канонические варианты нормализации, которые показываются
/// вверху как быстрый выбор «Уточнить».
Future<Product?> showProductPicker(
  BuildContext context, {
  List<String> quickNames = const [],
}) async {
  final result = await showProductPickerResult(context, quickNames: quickNames);
  return result?.product;
}

/// То же, что [showProductPicker], но с возможностью вернуть «Создать новый».
Future<ProductPickerResult?> showProductPickerResult(
  BuildContext context, {
  List<String> quickNames = const [],
  bool allowCreateNew = false,
}) {
  return showModalBottomSheet<ProductPickerResult>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _ProductPickerSheet(
      quickNames: quickNames,
      allowCreateNew: allowCreateNew,
    ),
  );
}

class _ProductPickerSheet extends StatefulWidget {
  const _ProductPickerSheet({
    required this.quickNames,
    this.allowCreateNew = false,
  });

  final List<String> quickNames;
  final bool allowCreateNew;

  @override
  State<_ProductPickerSheet> createState() => _ProductPickerSheetState();
}

class _ProductPickerSheetState extends State<_ProductPickerSheet> {
  late final TextEditingController _searchCtrl;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _searchCtrl = TextEditingController();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final db = DatabaseService.instance;
    final products = db
        .getProducts()
        .where((p) => _query.isEmpty || p.name.toLowerCase().contains(_query))
        .toList();
    final quick = <Product>[];
    if (_query.isEmpty) {
      for (final name in widget.quickNames) {
        final p = db.findProductByCanonicalName(name) ?? db.findProductByName(name);
        if (p != null && quick.every((e) => e.id != p.id)) quick.add(p);
      }
    }
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.7,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
              child: TextField(
                controller: _searchCtrl,
                autofocus: false,
                textInputAction: TextInputAction.search,
                onChanged: (value) =>
                    setState(() => _query = value.trim().toLowerCase()),
                decoration: InputDecoration(
                  hintText: 'Поиск продукта',
                  prefixIcon: const Icon(LucideIcons.search, size: 18),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Очистить',
                          icon: const Icon(LucideIcons.x, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _query = '');
                          },
                        ),
                ),
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: products.isEmpty && quick.isEmpty
                  ? Center(
                      child: Text(
                        'Ничего не найдено',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    )
                  : ListView(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      children: [
                        if (quick.isNotEmpty) ...[
                          _header(context, 'Варианты для уточнения'),
                          ...quick.map((p) => _tile(context, p)),
                          const Divider(height: 1),
                          _header(context, 'Вся база'),
                        ],
                        ...products.map((p) => _tile(context, p)),
                      ],
                    ),
            ),
            if (widget.allowCreateNew) ...[
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                child: SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () => Navigator.of(context)
                        .pop(const ProductPickerResult.createNew()),
                    icon: const Icon(LucideIcons.plus, size: 17),
                    label: const Text('Создать новый'),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context, String title) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
      child: Text(
        title,
        style: theme.textTheme.bodySmall!.copyWith(
          fontWeight: FontWeight.w700,
          color: c.accent,
        ),
      ),
    );
  }

  Widget _tile(BuildContext context, Product p) {
    final c = AppThemeColors.of(context);
    final now = DateTime.now();
    final pricePerKgNetto = p.pricePerKgNettoFor(now);
    final wastePercent = p.wastePercentFor(now);
    return ListTile(
      title: Text(
        p.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        'Нетто-кг: ${AppFormats.money(pricePerKgNetto)} · '
        'Отход ${AppFormats.percent(wastePercent)}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTheme.number(Theme.of(context).textTheme.bodySmall!)
            .copyWith(fontSize: 12.5),
      ),
      trailing: p.hasNoPrice
          ? Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: c.badgeContractBg,
                borderRadius: BorderRadius.circular(kRadiusBadge),
              ),
              child: Text(
                'Не указана цена',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: c.badgeContractText,
                ),
              ),
            )
          : null,
      onTap: () => Navigator.of(context).pop(ProductPickerResult.selected(p)),
    );
  }
}
