import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../models/product.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../utils/product_dedupe.dart';
import '../widgets/banquet_pattern_background.dart';
import '../widgets/empty_state_cta.dart';

/// Экран разбора накопленных дублей продуктов: пользователь выбирает
/// основную запись в каждой группе и подтверждает слияние.
class ProductMergeScreen extends StatefulWidget {
  const ProductMergeScreen({super.key});

  @override
  State<ProductMergeScreen> createState() => _ProductMergeScreenState();
}

class _ProductMergeScreenState extends State<ProductMergeScreen> {
  /// Выбранная основная запись по ключу группы.
  final Map<String, String> _primaryByGroup = {};

  String _groupKey(List<Product> group) {
    final ids = group.map((p) => p.id).toList()..sort();
    return ids.join('|');
  }

  Future<void> _confirmMerge(List<Product> group, Product primary) async {
    final duplicates = group.where((p) => p.id != primary.id).toList();
    if (duplicates.isEmpty) return;
    final duplicateNames = duplicates.map((p) => p.name).join(', ');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Объединить дубли?'),
        content: Text(
          'Основная запись: «${primary.name}».\n'
          'Будут объединены: $duplicateNames.\n\n'
          'Ссылки в рецептах и алиасы будут перенесены на основную запись, '
          'остальные записи будут скрыты.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Объединить'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final merged = await DatabaseService.instance.mergeDuplicateProducts(
      primary.id,
      duplicates.map((p) => p.id),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Объединено записей: $merged')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return BanquetPatternBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: const Text('Дубли продуктов')),
        body: ListenableBuilder(
          listenable: DatabaseService.instance,
          builder: (context, _) {
            final groups = findDuplicateProductGroups(
              DatabaseService.instance.getProducts(),
            );
            if (groups.isEmpty) {
              return EmptyStateCta(
                icon: LucideIcons.check,
                title: 'Дублей не найдено',
                message: 'В базе продуктов нет похожих записей для объединения.',
                actionLabel: 'К продуктам',
                onAction: () => Navigator.of(context).pop(),
              );
            }
            return ListView.separated(
              padding: const EdgeInsets.all(12),
              itemCount: groups.length + 1,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      'Найдено групп дублей: ${groups.length}. '
                      'Выберите основную запись в каждой группе.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  );
                }
                final group = groups[index - 1];
                final key = _groupKey(group);
                final selectedId = group.any((p) => p.id == _primaryByGroup[key])
                    ? _primaryByGroup[key]!
                    : group.first.id;
                final primary = group.firstWhere((p) => p.id == selectedId);
                return _DuplicateGroupCard(
                  group: group,
                  selectedId: selectedId,
                  onSelect: (id) => setState(() => _primaryByGroup[key] = id),
                  onMerge: () => _confirmMerge(group, primary),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _DuplicateGroupCard extends StatelessWidget {
  const _DuplicateGroupCard({
    required this.group,
    required this.selectedId,
    required this.onSelect,
    required this.onMerge,
  });

  final List<Product> group;
  final String selectedId;
  final ValueChanged<String> onSelect;
  final VoidCallback onMerge;

  String _priceLabel(Product product) {
    if (product.price <= 0 || !product.price.isFinite) return 'цена не указана';
    return '${AppFormats.number(product.price, decimals: 2)} BYN '
        '${product.priceBase.label}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    return Container(
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(kRadiusCard),
        border: Border.all(color: c.cardBorder, width: 1),
      ),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < group.length; i++) ...[
            if (i > 0) const Divider(height: 16),
            _ProductChoiceRow(
              product: group[i],
              selected: group[i].id == selectedId,
              priceLabel: _priceLabel(group[i]),
              onTap: () => onSelect(group[i].id),
            ),
          ],
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: onMerge,
              icon: const Icon(LucideIcons.check, size: 18),
              label: Text('Объединить ${group.length} записей'),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Основная: «${group.firstWhere((p) => p.id == selectedId).name}»',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _ProductChoiceRow extends StatelessWidget {
  const _ProductChoiceRow({
    required this.product,
    required this.selected,
    required this.priceLabel,
    required this.onTap,
  });

  final Product product;
  final bool selected;
  final String priceLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(kRadiusBadge),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 20,
              height: 20,
              margin: const EdgeInsets.only(top: 2),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected ? c.accent : c.cardBorder,
                  width: 2,
                ),
              ),
              child: selected
                  ? Center(
                      child: Icon(
                        LucideIcons.check,
                        size: 12,
                        color: c.accent,
                      ),
                    )
                  : null,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    product.name,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${product.category} · $priceLabel',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
