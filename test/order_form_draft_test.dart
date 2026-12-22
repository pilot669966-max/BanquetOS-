import 'dart:io';

import 'package:chef_book/data/database_service.dart';
import 'package:chef_book/models/banquet_order.dart';
import 'package:chef_book/models/menu_template.dart';
import 'package:chef_book/screens/order_form_sheet.dart';
import 'package:chef_book/utils/formatters.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FormHarness extends StatefulWidget {
  const _FormHarness({this.order, this.draft});

  final BanquetOrder? order;
  final BanquetOrder? draft;

  @override
  State<_FormHarness> createState() => _FormHarnessState();
}

class _FormHarnessState extends State<_FormHarness> {
  bool? result;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ElevatedButton(
          onPressed: () async {
            final saved = await showOrderFormSheet(
              context,
              order: widget.order,
              draft: widget.draft,
            );
            if (mounted) setState(() => result = saved);
          },
          child: const Text('Открыть форму'),
        ),
      ),
    );
  }
}

Finder _fieldByLabel(String label) => find.byWidgetPredicate(
      (widget) =>
          widget is TextField && widget.decoration?.labelText == label,
    );

Future<_FormHarnessState> _openForm(
  WidgetTester tester, {
  BanquetOrder? order,
  BanquetOrder? draft,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: _FormHarness(order: order, draft: draft),
    ),
  );
  await tester.tap(find.text('Открыть форму'));
  await tester.pumpAndSettle();
  return tester.state<_FormHarnessState>(find.byType(_FormHarness));
}

Future<void> _tapSave(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pump();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pumpAndSettle();
}

BanquetOrder _sampleDraft() => BanquetOrder(
      id: 'draft-1',
      customer: 'ООО «Черновик» (Петров П.П.)',
      guestCount: 8,
      eventDate: DateTime(2026, 7, 15),
      status: OrderStatus.prepayment,
      prepaymentPercent: 30,
      prepaymentAmount: 150,
      comment: 'Комментарий из черновика',
      dishes: [
        OrderDish(
          recipeId: 'r1',
          dishName: 'Салат «Цезарь»',
          yieldGrams: 150,
          portions: 8,
          pricePerPortion: 12.5,
        ),
        OrderDish(
          recipeId: 'r2',
          dishName: 'Борщ',
          yieldGrams: 250,
          portions: 8,
          pricePerPortion: 8,
        ),
      ],
      extraExpenses: [
        OrderExtraExpense(
          id: 'exp-1',
          title: 'Доставка',
          category: OrderExtraExpenseCategory.delivery,
          costPrice: 20,
          clientPrice: 30,
        ),
      ],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('chefbook_form_draft');
    await DatabaseService.instance.init(path: dir.path, inMemory: true);
    await DatabaseService.instance.saveMenuTemplate(
      MenuTemplate(
        id: 'tpl-1',
        name: 'Банкетный сет',
        tag: 'Банкет',
        baseGuestsCount: 10,
        items: [
          MenuTemplateItem(
            id: 'tpl-item-1',
            templateId: 'tpl-1',
            recipeId: 'r1',
            basePortions: 10,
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

  testWidgets('draft предзаполняет форму, скрывает шаблоны и сохраняет данные',
      (tester) async {
    final draft = _sampleDraft();
    final state = await _openForm(tester, draft: draft);

    expect(
      tester.widget<TextField>(_fieldByLabel('Заказчик / организация')).controller?.text,
      draft.customer,
    );
    expect(
      tester.widget<TextField>(_fieldByLabel('Кол-во гостей')).controller?.text,
      '8',
    );
    expect(
      tester.widget<TextField>(_fieldByLabel('Дата')).controller?.text,
      AppFormats.date(draft.eventDate),
    );
    expect(find.text('Блюд: 2 · гостей: 8'), findsOneWidget);
    expect(find.text('Заполнить из шаблона (необязательно)'), findsNothing);

    await tester.enterText(
      _fieldByLabel('Заказчик / организация'),
      'Новый заказчик',
    );
    await tester.enterText(_fieldByLabel('Кол-во гостей'), '12');
    await _tapSave(tester, 'Создать заказ');

    expect(state.result, isTrue);
    final orders = DatabaseService.instance.getOrders();
    expect(orders, hasLength(1));
    final saved = orders.single;
    expect(saved.id, draft.id);
    expect(saved.customer, 'Новый заказчик');
    expect(saved.guestCount, 12);
    expect(saved.status, OrderStatus.prepayment);
    expect(saved.prepaymentPercent, 30);
    expect(saved.prepaymentAmount, 150);
    expect(saved.comment, 'Комментарий из черновика');
    expect(saved.extraExpenses, hasLength(1));
    expect(saved.extraExpenses.single.title, 'Доставка');
    expect(saved.dishes, hasLength(2));
    expect(saved.dishes.map((d) => d.recipeId), ['r1', 'r2']);
    expect(saved.dishes.first.portions, 8);
  });

  testWidgets('повторное сохранение черновика не дублирует заказ',
      (tester) async {
    final draft = _sampleDraft();
    await _openForm(tester, draft: draft);
    await _tapSave(tester, 'Создать заказ');
    expect(DatabaseService.instance.getOrders(), hasLength(1));

    final again = await _openForm(tester, draft: draft);
    await _tapSave(tester, 'Создать заказ');

    expect(again.result, isTrue);
    expect(DatabaseService.instance.getOrders(), hasLength(1));
  });

  testWidgets('старый сценарий order: сохраняет редактирование заказа',
      (tester) async {
    final existing = BanquetOrder(
      id: 'order-old',
      customer: 'Старый заказчик',
      guestCount: 5,
      eventDate: DateTime(2026, 8, 1),
      dishes: [
        OrderDish(
          recipeId: 'r1',
          dishName: 'Салат «Цезарь»',
          yieldGrams: 150,
          portions: 5,
          pricePerPortion: 12.5,
        ),
      ],
    );
    await tester.runAsync(
      () => DatabaseService.instance.saveOrder(existing),
    );

    final state = await _openForm(tester, order: existing);
    expect(find.text('Параметры заказа'), findsOneWidget);
    expect(find.text('Заполнить из шаблона (необязательно)'), findsNothing);

    await tester.enterText(
      _fieldByLabel('Заказчик / организация'),
      'Изменённый заказчик',
    );
    await tester.enterText(_fieldByLabel('Кол-во гостей'), '7');
    await _tapSave(tester, 'Сохранить изменения');

    expect(state.result, isTrue);
    final orders = DatabaseService.instance.getOrders();
    expect(orders, hasLength(1));
    final saved = orders.single;
    expect(saved.id, 'order-old');
    expect(saved.customer, 'Изменённый заказчик');
    expect(saved.guestCount, 7);
    expect(saved.dishes, hasLength(1));
    expect(saved.dishes.single.portions, 5);
  });
}
