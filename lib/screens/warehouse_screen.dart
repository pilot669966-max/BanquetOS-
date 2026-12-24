import 'dart:async';

import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../models/inventory_item.dart';
import '../models/stock_movement.dart';
import '../services/role_service.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/banquet_pattern_background.dart';
import '../widgets/stock_movement_sheet.dart';
import '../widgets/warehouse/warehouse_controls.dart';
import '../widgets/warehouse/warehouse_filters.dart';
import '../widgets/warehouse/warehouse_history_tab.dart';
import '../widgets/warehouse/warehouse_stock_tab.dart';

/// Экран склада: остатки продуктов, поиск/фильтр по категориям и история
/// движений (приход, расход, списание).
class WarehouseScreen extends StatefulWidget {
  const WarehouseScreen({super.key});

  @override
  State<WarehouseScreen> createState() => _WarehouseScreenState();
}

class _WarehouseScreenState extends State<WarehouseScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  String? _category;
  bool _showHistory = false;

  @override
  void initState() {
    super.initState();
    unawaited(RoleService.instance.init());
  }

  bool get _canEdit => RoleService.instance.canEditWarehouse;

  void _showNoAccess() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Недостаточно прав для изменения склада')),
    );
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _openMovement(
    InventoryItem item,
    StockMovementType type,
  ) async {
    if (!_canEdit) {
      _showNoAccess();
      return;
    }
    final saved = await showStockMovementSheet(
      context,
      item: item,
      initialType: type,
    );
    if (saved != true || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Движение сохранено: ${item.name}')),
    );
  }

  Future<void> _deleteMovement(StockMovement movement) async {
    if (!_canEdit) {
      _showNoAccess();
      return;
    }
    final c = AppThemeColors.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Отменить движение?'),
        content: const Text(
          'Запись будет удалена, а остаток позиции пересчитан.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text('Отменить движение', style: TextStyle(color: c.danger)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await DatabaseService.instance.deleteStockMovement(movement.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Движение отменено')),
      );
    } on InsufficientStockException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Нельзя отменить приход: остаток уже израсходован '
            '(доступно ${AppFormats.number(e.available)}).',
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось отменить движение')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return BanquetPatternBackground(
      child: Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(title: const Text('Склад')),
      body: ListenableBuilder(
        listenable: Listenable.merge([
          DatabaseService.instance,
          RoleService.instance,
        ]),
        builder: (context, _) {
          final db = DatabaseService.instance;
          final canEdit = RoleService.instance.canEditWarehouse;
          final items = db.getInventoryItems();
          final movements = db.getStockMovements();
          final products = {for (final product in db.getProducts()) product.id: product};
          final categories = db.getSettings().productCategories;
          final selectedCategory =
              categories.contains(_category) ? _category : null;
          final visibleItems =
              filterWarehouseItems(items, products, _query, selectedCategory);
          final visibleMovements = filterWarehouseMovements(
            movements,
            items,
            products,
            _query,
            selectedCategory,
          );
          final namesById = <String, String>{
            for (final item in items) item.id: item.name,
            for (final product in products.values)
              if (!items.any((item) => item.id == product.id))
                product.id: product.name,
          };

          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                child: Column(
                  children: [
                    TextField(
                      key: const Key('warehouse-search'),
                      controller: _searchController,
                      onChanged: (value) =>
                          setState(() => _query = value.trim().toLowerCase()),
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: 'Поиск по складу',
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
                    if (!canEdit) ...[
                      const SizedBox(height: 8),
                      const WarehouseReadOnlyNotice(
                        message:
                            'Только просмотр: недостаточно прав для изменения склада.',
                      ),
                    ],
                    const SizedBox(height: 8),
                    WarehouseModeToggle(
                      showHistory: _showHistory,
                      stockCount: items.length,
                      historyCount: movements.length,
                      onChanged: (showHistory) =>
                          setState(() => _showHistory = showHistory),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 36,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          WarehouseCategoryChip(
                            label: 'Все',
                            selected: selectedCategory == null,
                            onSelected: () => setState(() => _category = null),
                          ),
                          for (final category in categories) ...[
                            const SizedBox(width: 6),
                            WarehouseCategoryChip(
                              label: category,
                              selected: selectedCategory == category,
                              onSelected: () => setState(
                                () => _category =
                                    selectedCategory == category
                                        ? null
                                        : category,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: _showHistory
                    ? WarehouseHistoryTab(
                        movements: visibleMovements,
                        hasAnyMovements: movements.isNotEmpty,
                        namesById: namesById,
                        canEdit: canEdit,
                        onDelete: _deleteMovement,
                      )
                    : WarehouseStockTab(
                        items: visibleItems,
                        hasAnyItems: items.isNotEmpty,
                        products: products,
                        canEdit: canEdit,
                        onTapItem: (item) => canEdit
                            ? _openMovement(item, StockMovementType.income)
                            : _showNoAccess(),
                        onAction: _openMovement,
                      ),
              ),
            ],
          );
        },
      ),
      ),
    );
  }
}
