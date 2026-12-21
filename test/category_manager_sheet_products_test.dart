import 'package:chef_book/theme/app_theme.dart';
import 'package:chef_book/widgets/category_manager_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Самодостаточный harness: кнопка открывает шторку, результат её закрытия
/// сохраняется в [returned].
class _ProductsHarness extends StatefulWidget {
  const _ProductsHarness({
    required this.categories,
    required this.onAdd,
    required this.onRemove,
  });

  final List<String> categories;
  final Future<bool> Function(String category) onAdd;
  final Future<void> Function(String category) onRemove;

  @override
  State<_ProductsHarness> createState() => _ProductsHarnessState();
}

class _ProductsHarnessState extends State<_ProductsHarness> {
  String? returned;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ElevatedButton(
          onPressed: () async {
            final value = await showModalBottomSheet<String>(
              context: context,
              builder: (_) => CategoryManagerSheet(
                title: 'Категории продуктов',
                categories: widget.categories,
                onAdd: widget.onAdd,
                onRemove: widget.onRemove,
              ),
            );
            if (mounted) setState(() => returned = value);
          },
          child: const Text('Открыть'),
        ),
      ),
    );
  }
}

Future<_ProductsHarnessState> _openSheet(
  WidgetTester tester, {
  List<String> categories = const ['Мясо', 'Овощи'],
  Future<bool> Function(String category)? onAdd,
  Future<void> Function(String category)? onRemove,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: _ProductsHarness(
        categories: categories,
        onAdd: onAdd ?? (_) async => true,
        onRemove: onRemove ?? (_) async {},
      ),
    ),
  );
  await tester.tap(find.text('Открыть'));
  await tester.pumpAndSettle();
  return tester.state<_ProductsHarnessState>(find.byType(_ProductsHarness));
}

void main() {
  testWidgets('подсказка поля соответствует категориям продуктов',
      (tester) async {
    await _openSheet(tester);

    expect(find.text('Новая категория продуктов'), findsOneWidget);
    expect(find.text('Добавить'), findsOneWidget);
  });

  testWidgets('добавление вызывает onAdd, закрывает шторку и возвращает значение',
      (tester) async {
    final added = <String>[];
    final state = await _openSheet(
      tester,
      onAdd: (category) async {
        added.add(category);
        return true;
      },
    );

    await tester.enterText(
        find.byKey(const Key('category-add-field')), 'Специи');
    await tester.tap(find.byKey(const Key('category-add-button')));
    await tester.pumpAndSettle();

    expect(added, ['Специи']);
    expect(find.byType(CategoryManagerSheet), findsNothing);
    expect(state.returned, 'Специи');
  });

  testWidgets('удаление вызывает onRemove и убирает категорию из списка',
      (tester) async {
    final removed = <String>[];
    await _openSheet(
      tester,
      onRemove: (category) async {
        removed.add(category);
      },
    );

    await tester.tap(find.byTooltip('Удалить категорию').first);
    await tester.pumpAndSettle();

    expect(removed, ['Мясо']);
    expect(find.text('Мясо'), findsNothing);
    expect(find.text('Овощи'), findsOneWidget);
  });

  testWidgets('дубликат без учёта регистра блокируется', (tester) async {
    var addCalls = 0;
    await _openSheet(
      tester,
      onAdd: (_) async {
        addCalls++;
        return true;
      },
    );

    await tester.enterText(find.byKey(const Key('category-add-field')), 'мясо');
    await tester.tap(find.byKey(const Key('category-add-button')));
    await tester.pumpAndSettle();

    expect(find.text('Такая категория уже есть'), findsOneWidget);
    expect(addCalls, 0);
  });

  testWidgets('при единственной категории удаление недоступно', (tester) async {
    var removeCalls = 0;
    await _openSheet(
      tester,
      categories: const ['Мясо'],
      onRemove: (_) async {
        removeCalls++;
      },
    );

    final buttonFinder = find.byWidgetPredicate((w) =>
        w is IconButton && w.tooltip == 'Нельзя удалить последнюю категорию');
    expect(buttonFinder, findsOneWidget);
    final deleteButton = tester.widget<IconButton>(buttonFinder);
    expect(deleteButton.onPressed, isNull);

    await tester.tap(buttonFinder);
    await tester.pumpAndSettle();
    expect(removeCalls, 0);
  });
}
