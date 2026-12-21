import 'package:chef_book/theme/app_theme.dart';
import 'package:chef_book/widgets/category_manager_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Самодостаточный harness: кнопка открывает шторку, результат её закрытия
/// сохраняется в [returned].
class _DishesHarness extends StatefulWidget {
  const _DishesHarness({
    required this.categories,
    required this.onAdd,
    required this.onRemove,
  });

  final List<String> categories;
  final Future<bool> Function(String category) onAdd;
  final Future<void> Function(String category) onRemove;

  @override
  State<_DishesHarness> createState() => _DishesHarnessState();
}

class _DishesHarnessState extends State<_DishesHarness> {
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
                title: 'Категории блюд',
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

Future<_DishesHarnessState> _openSheet(
  WidgetTester tester, {
  List<String> categories = const ['Супы', 'Салаты'],
  Future<bool> Function(String category)? onAdd,
  Future<void> Function(String category)? onRemove,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: _DishesHarness(
        categories: categories,
        onAdd: onAdd ?? (_) async => true,
        onRemove: onRemove ?? (_) async {},
      ),
    ),
  );
  await tester.tap(find.text('Открыть'));
  await tester.pumpAndSettle();
  return tester.state<_DishesHarnessState>(find.byType(_DishesHarness));
}

void main() {
  testWidgets('подсказка поля соответствует категориям блюд', (tester) async {
    await _openSheet(tester);

    expect(find.text('Новая категория блюд'), findsOneWidget);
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
        find.byKey(const Key('category-add-field')), 'Десерты');
    await tester.tap(find.byKey(const Key('category-add-button')));
    await tester.pumpAndSettle();

    expect(added, ['Десерты']);
    expect(find.byType(CategoryManagerSheet), findsNothing);
    expect(state.returned, 'Десерты');
  });

  testWidgets('пустое поле показывает ошибку и не вызывает onAdd',
      (tester) async {
    var addCalls = 0;
    await _openSheet(
      tester,
      onAdd: (_) async {
        addCalls++;
        return true;
      },
    );

    await tester.tap(find.byKey(const Key('category-add-button')));
    await tester.pumpAndSettle();

    expect(find.text('Введите название категории'), findsOneWidget);
    expect(addCalls, 0);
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

    await tester.enterText(find.byKey(const Key('category-add-field')), 'супы');
    await tester.tap(find.byKey(const Key('category-add-button')));
    await tester.pumpAndSettle();

    expect(find.text('Такая категория уже есть'), findsOneWidget);
    expect(addCalls, 0);
  });

  testWidgets('при единственной категории удаление недоступно', (tester) async {
    var removeCalls = 0;
    await _openSheet(
      tester,
      categories: const ['Супы'],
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
