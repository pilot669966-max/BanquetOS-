import 'dart:io';

import 'package:chef_book/data/database_service.dart';
import 'package:chef_book/models/order_import_draft.dart';
import 'package:chef_book/models/product.dart';
import 'package:chef_book/models/recipe.dart';
import 'package:chef_book/screens/orders/order_import_review_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _ReviewHarness extends StatefulWidget {
  const _ReviewHarness({required this.draft});

  final OrderImportDraft draft;

  @override
  State<_ReviewHarness> createState() => _ReviewHarnessState();
}

class _ReviewHarnessState extends State<_ReviewHarness> {
  String? result;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ElevatedButton(
          onPressed: () async {
            final id = await Navigator.of(context).push<String>(
              MaterialPageRoute(
                builder: (_) => OrderImportReviewScreen(draft: widget.draft),
              ),
            );
            if (mounted) setState(() => result = id);
          },
          child: const Text('Открыть проверку'),
        ),
      ),
    );
  }
}

Finder _fieldByLabel(String label) => find.byWidgetPredicate(
      (widget) =>
          widget is TextField && widget.decoration?.labelText == label,
    );

Future<void> _tapAndSettle(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pump();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('chefbook_import_review');
    final db = DatabaseService.instance;
    await db.init(path: dir.path, inMemory: true);
    await db.saveProduct(
      Product(
        id: 'p1',
        name: 'Ингредиент тестовый',
        price: 10,
        priceBase: PriceBase.perKg,
        grossWeight: 1000,
        nettoWeight: 1000,
      ),
    );
    await db.saveRecipe(
      Recipe(
        id: 'r1',
        name: 'Цезарь с курицей',
        category: 'Салаты',
        yieldGrams: 150,
        salePrice: 9,
        ingredients: [
          RecipeIngredient(
            productId: 'p1',
            productName: 'Ингредиент тестовый',
            nettoGrams: 100,
          ),
        ],
      ),
    );
  });

  setUp(() async {
    final db = DatabaseService.instance;
    for (final order in db.getOrders()) {
      await db.deleteOrder(order.id);
    }
  });

  testWidgets('проверка импорта сопоставляет блюда и сохраняет заказ из формы',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final draft = OrderImportDraft(
      customer: 'Иванов',
      guestCount: 8,
      eventDate: DateTime(2026, 12, 25),
      comment: 'Без орехов',
      dishes: [
        ImportedDishDraft(id: 'dish-1', name: 'Салат Цезарь'),
        ImportedDishDraft(
          id: 'dish-2',
          name: 'Авторский лимонад',
          portions: 3,
          pricePerPortion: 5,
          yieldGrams: 250,
        ),
      ],
    );

    await tester.pumpWidget(MaterialApp(home: _ReviewHarness(draft: draft)));
    await tester.tap(find.text('Открыть проверку'));
    await tester.pumpAndSettle();

    expect(find.text('Проверка заказа'), findsOneWidget);
    expect(find.text('Салат Цезарь'), findsOneWidget);
    expect(find.text('Авторский лимонад'), findsOneWidget);
    expect(find.textContaining('Рецепт: Цезарь с курицей'), findsOneWidget);
    expect(find.text('Рецепт не сопоставлен — кастомное блюдо'), findsOneWidget);
    expect(
      find.text(
        'Блюдо не сопоставлено с рецептом: выберите рецепт или оставьте кастомным.',
      ),
      findsOneWidget,
    );

    await tester.enterText(_fieldByLabel('Заказчик'), 'ООО Ромашка');
    // Пока открыта форма, под ней крутится индикатор _submitting, поэтому
    // pumpAndSettle здесь неприменим — прокручиваем анимацию листа вручную.
    await tester.tap(find.text('Оформить заказ'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Блюд: 2 · гостей: 8'), findsOneWidget);
    await _tapAndSettle(tester, 'Создать заказ');

    final state = tester.state<_ReviewHarnessState>(
      find.byType(_ReviewHarness),
    );
    expect(state.result, isNotNull);

    final orders = DatabaseService.instance.getOrders();
    expect(orders, hasLength(1));
    final saved = orders.single;
    expect(saved.id, state.result);
    expect(saved.customer, 'ООО Ромашка');
    expect(saved.guestCount, 8);
    expect(saved.eventDate, DateTime(2026, 12, 25));
    expect(saved.comment, 'Без орехов');
    expect(saved.dishes, hasLength(2));
    expect(saved.dishes.every((d) => d.recipeId.isNotEmpty), isTrue);

    final caesar = saved.dishes.firstWhere((d) => d.recipeId == 'r1');
    expect(caesar.dishName, 'Цезарь с курицей');
    expect(caesar.portions, 8);
    expect(caesar.pricePerPortion, 9);
    expect(caesar.yieldGrams, 150);

    final custom = saved.dishes.firstWhere((d) => d.recipeId.startsWith('custom:'));
    expect(custom.dishName, 'Авторский лимонад');
    expect(custom.portions, 3);
    expect(custom.pricePerPortion, 5);
    expect(custom.yieldGrams, 250);
  });
}
