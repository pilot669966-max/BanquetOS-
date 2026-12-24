import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../models/price_history_entry.dart';
import '../models/product.dart';
import '../services/role_service.dart';
import '../theme/app_theme.dart';
import '../widgets/banquet_pattern_background.dart';
import '../widgets/empty_state_cta.dart';
import '../widgets/price_history_sheet.dart';
import '../widgets/product_row.dart';
import 'import/file_import_screen.dart';
import 'product_edit_screen.dart';
import 'product_merge_screen.dart';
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

  /// Проверка права на изменение цен с понятным сообщением.
  bool _canEditPrices() {
    if (RoleService.instance.canEditPrices) return true;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Недостаточно прав для изменения цен'),
      ),
    );
    return false;
  }

  /// Сканер чеков/накладных: фото -> ИИ -> предпросмотр -> база продуктов.
  Future<void> _openReceiptScanner() async {
    if (!_canEditPrices()) return;
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const ReceiptScanScreen()),
    );
    if (!mounted || result == null) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result)));
  }

  void _resetFilters() {
    _searchController.clear();
    setState(() {
      _query = '';
      _category = null;
    });
  }

  /// Экран разбора и подтверждаемого слияния накопленных дублей.
  Future<void> _openProductMerge() async {
    if (!_canEditPrices()) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const ProductMergeScreen()),
    );
  }

  /// Импорт прайсов из PDF/Excel/TXT/CSV с предпросмотром.
  Future<void> _openFileImport() async {
    if (!_canEditPrices()) return;
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const FileImportScreen()),
    );
    if (!mounted || result == null) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result)));
  }

  @override
  Widget build(BuildContext context) {
    return BanquetPatternBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: const Text('Продукты'),
          actions: [
            IconButton(
              tooltip: 'Объединить дубли',
              icon: const Icon(LucideIcons.copy, size: 20),
              onPressed: _openProductMerge,
            ),
          ],
        ),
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
                // История читается один раз на перестройку списка, а не в
                // itemBuilder на каждую строку.
                final histories = <String, List<PriceHistoryEntry>>{
                  for (final product in products)
                    product.id: db.getPriceHistory(product.id),
                };
                if (products.isEmpty) {
                  final hasFilter =
                      _query.isNotEmpty || filterCategory != null;
                  return EmptyStateCta(
                    icon: LucideIcons.packageOpen,
                    title: hasFilter
                        ? 'Ничего не найдено'
                        : 'База продуктов пуста',
                    message: hasFilter
                        ? 'Проверьте название или очистите поиск.'
                        : 'Добавьте первое сырьё вручную или импортируйте прайс.',
                    actionLabel:
                        hasFilter ? 'Сбросить фильтр' : 'Добавить продукт',
                    actionIcon: hasFilter ? LucideIcons.x : LucideIcons.plus,
                    onAction: hasFilter ? _resetFilters : _openProductForm,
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
                        itemBuilder: (context, index) {
                          final product = products[index];
                          final history =
                              histories[product.id] ?? const <PriceHistoryEntry>[];
                          return ProductRow(
                            product: product,
                            onTap: () => _openProductForm(product),
                            priceHistory: history,
                            onHistoryTap: () => showPriceHistorySheet(
                              context,
                              productId: product.id,
                              productName: product.name,
                              entries: history,
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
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
    final c = AppThemeColors.of(context);
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      selectedColor: c.accent,
      labelStyle: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: selected ? c.onAccent : c.textPrimary,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kRadiusBadge),
        side: selected ? BorderSide.none : BorderSide(color: c.cardBorder, width: 1),
      ),
      onSelected: (_) => onSelected(),
    );
  }
}

