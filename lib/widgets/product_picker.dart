import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../models/product.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';

/// BottomSheet выбора продукта из базы «Продукты» с живым поиском.
/// [quickNames] — канонические варианты нормализации, которые показываются
/// вверху как быстрый выбор «Уточнить».
Future<Product?> showProductPicker(
  BuildContext context, {
  List<String> quickNames = const [],
}) {
  return showModalBottomSheet<Product>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _ProductPickerSheet(quickNames: quickNames),
  );
}

class _ProductPickerSheet extends StatefulWidget {
  const _ProductPickerSheet({required this.quickNames});

  final List<String> quickNames;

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
        final p = db.findProductByCanonicalName(name);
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
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context, String title) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
      child: Text(
        title,
        style: theme.textTheme.bodySmall!.copyWith(
          fontWeight: FontWeight.w700,
          color: AppColors.accent,
        ),
      ),
    );
  }

  Widget _tile(BuildContext context, Product p) {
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
                color: AppColors.badgeContractBg,
                borderRadius: BorderRadius.circular(kRadiusBadge),
              ),
              child: const Text(
                'Не указана цена',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppColors.badgeContractText,
                ),
              ),
            )
          : null,
      onTap: () => Navigator.of(context).pop(p),
    );
  }
}
