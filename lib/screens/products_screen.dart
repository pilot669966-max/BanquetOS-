import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../models/product.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import 'import/file_import_screen.dart';
import 'product_edit_screen.dart';
import 'scanner/receipt_scan_screen.dart';

/// Экран 3: «Продукты» — база сырья, цены BYN, брутто/нетто и КБЖУ.
class ProductsScreen extends StatefulWidget {
  const ProductsScreen({super.key});

  @override
  State<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends State<ProductsScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  String? _category;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _openProductForm([Product? product]) async {
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => ProductEditScreen(product: product)),
    );
    if (!mounted || result == null) return;
    final message = result == 'deleted'
        ? 'Продукт удалён'
        : (product == null ? 'Продукт добавлен' : 'Продукт сохранён');
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  /// Сканер чеков/накладных: фото -> ИИ -> предпросмотр -> база продуктов.
  Future<void> _openReceiptScanner() async {
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const ReceiptScanScreen()),
    );
    if (!mounted || result == null) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result)));
  }

  /// Импорт прайсов из PDF/Excel/TXT/CSV с предпросмотром.
  Future<void> _openFileImport() async {
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const FileImportScreen()),
    );
    if (!mounted || result == null) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Продукты')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: Column(
              children: [
                TextField(
                  controller: _searchController,
                  onChanged: (value) => setState(() => _query = value.trim().toLowerCase()),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Поиск продукта',
                    prefixIcon: const Icon(LucideIcons.search, size: 18),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Очистить',
                            icon: const Icon(LucideIcons.x, size: 18),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _query = '');
                            },
                          ),
                  ),
                ),
                const SizedBox(height: 8),
                ListenableBuilder(
                  listenable: DatabaseService.instance,
                  builder: (context, _) {
                    final categories = DatabaseService.instance
                        .getSettings()
                        .productCategories;
                    final selected =
                        categories.contains(_category) ? _category : null;
                    return SizedBox(
                      height: 36,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          _ProductCategoryChip(
                            label: 'Все',
                            selected: selected == null,
                            onSelected: () => setState(() => _category = null),
                          ),
                          for (final category in categories) ...[
                            const SizedBox(width: 6),
                            _ProductCategoryChip(
                              label: category,
                              selected: selected == category,
                              onSelected: () => setState(
                                () => _category = selected == category ? null : category,
                              ),
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: () => _openProductForm(),
                    icon: const Icon(LucideIcons.plus, size: 18),
                    label: const Text('Добавить вручную'),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        onPressed: _openReceiptScanner,
                        icon: const Icon(LucideIcons.receipt, size: 16),
                        label: const Text('Сканер чеков'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        onPressed: _openFileImport,
                        icon: const Icon(LucideIcons.fileSpreadsheet, size: 16),
                        label: const Text('Импорт из файла'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListenableBuilder(
              listenable: DatabaseService.instance,
              builder: (context, _) {
                final db = DatabaseService.instance;
                final categories = db.getSettings().productCategories;
                final filterCategory =
                    categories.contains(_category) ? _category : null;
                final all = db.getProducts();
                final products = all.where((p) {
                  if (filterCategory != null && p.category != filterCategory) {
                    return false;
                  }
                  if (_query.isEmpty) return true;
                  return p.name.toLowerCase().contains(_query);
                }).toList();
                if (products.isEmpty) {
                  return _EmptyProducts(
                    hasQuery: _query.isNotEmpty || filterCategory != null,
                  );
                }
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
                      child: Row(
                        children: [
                          Text(
                            'Найдено: ${products.length}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: ListView.separated(
                        padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
                        itemCount: products.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 6),
                        itemBuilder: (context, index) => _ProductRow(
                          product: products[index],
                          onTap: () => _openProductForm(products[index]),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Пилюля-фильтр категории продукта.
class _ProductCategoryChip extends StatelessWidget {
  const _ProductCategoryChip({
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      selectedColor: AppColors.accent,
      labelStyle: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: selected ? AppColors.card : AppColors.textPrimary,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kRadiusBadge),
        side: selected ? BorderSide.none : kCardBorderSide,
      ),
      onSelected: (_) => onSelected(),
    );
  }
}

class _EmptyProducts extends StatelessWidget {
  const _EmptyProducts({required this.hasQuery});

  final bool hasQuery;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(LucideIcons.packageOpen, size: 40, color: AppColors.textSecondary),
            const SizedBox(height: 8),
            Text(
              hasQuery ? 'Ничего не найдено' : 'База продуктов пуста',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              hasQuery
                  ? 'Проверьте название или очистите поиск.'
                  : 'Нажмите «Добавить вручную», чтобы внести первое сырьё.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

/// Компактная строка продукта: название, брутто/нетто/отход, КБЖУ и цены.
class _ProductRow extends StatelessWidget {
  const _ProductRow({required this.product, required this.onTap});

  final Product product;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall!;
    final now = DateTime.now();
    final wastePercent = product.wastePercentFor(now);
    final pricePerKgNetto = product.pricePerKgNettoFor(now);
    return Material(
      color: AppColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kRadiusCard),
        side: kCardBorderSide,
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(kRadiusCard),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            product.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium!.copyWith(
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 110),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.background,
                              borderRadius: BorderRadius.circular(kRadiusBadge),
                              border: Border.fromBorderSide(kCardBorderSide),
                            ),
                            child: Text(
                              product.category,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Брутто ${AppFormats.number(product.grossWeight)} г · '
                      'Нетто ${AppFormats.number(product.nettoWeight)} г · '
                      'Отход ${AppFormats.percent(wastePercent)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.number(small, bold: false).copyWith(fontSize: 12.5),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      'К ${AppFormats.number(product.kcal, decimals: 1)} · '
                      'Б ${AppFormats.number(product.protein, decimals: 1)} · '
                      'Ж ${AppFormats.number(product.fat, decimals: 1)} · '
                      'У ${AppFormats.number(product.carbs, decimals: 1)} на 100 г',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.number(small, bold: false).copyWith(fontSize: 12.5),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 120,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (product.hasNoPrice)
                      Container(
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
                    else
                      Text(
                        AppFormats.money(product.price),
                        textAlign: TextAlign.right,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTheme.number(
                          theme.textTheme.bodyMedium!,
                          bold: true,
                        ).copyWith(fontSize: 13),
                      ),
                    const SizedBox(height: 1),
                    Text(
                      product.priceBase.label,
                      textAlign: TextAlign.right,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: small.copyWith(fontSize: 12),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      'Нетто-кг: ${AppFormats.money(pricePerKgNetto)}',
                      textAlign: TextAlign.right,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.number(small, bold: true).copyWith(fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
