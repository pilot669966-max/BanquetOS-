STATUS: COMPLETED
# План: BanquetOS — импорт заказа (текст/фото/Excel) и быстрый калькулятор сметы

> **Правила (`AGENTS.md`):** работать только в своей ветви; не трогать чужие файлы и не
> редактировать `PLAN.md` в параллельных ветвях; правки точечно через `edit`; новых
> зависимостей не добавлять; UI-файлы держать ~<=300 строк; стиль — скругления 12–16,
> отступы кратны 8; комментарии на русском только для сложной логики; после правок в `lib/` —
> `flutter analyze --no-pub <файл>`; ошибки отсутствующих API соседних ветвей до интеграции
> допустимы.

## Контракт и допущения (фиксируется до параллельной работы)

> **Допущения:** эндпоинт `/ai/generate` уже доступен через `GeminiService._ask`; доработка
> воркера не требуется. Распознавание текста/фото/`.xls` требует сети; после получения
> черновика правка и сохранение работают офлайн. `.xlsx`/`.csv` разбираются локально,
> `.xls` — через Gemini. Себестоимость в калькуляторе считается по текущим ценам продуктов
> на текущую дату через `recipeCostPerPortion` (полуфабрикаты разворачиваются резолвером).

**Модели черновика импорта (`lib/models/order_import_draft.dart`):**
- `enum OrderImportSource { text, photo, excel }`.
- `class ImportedDishDraft { String id; String name; String? recipeId; double? portions;
  double? pricePerPortion; double? yieldGrams; String note; }` + `copyWith`, `toJson`, `fromJson`.
  `id` — локальный стабильный ID (при отсутствии в JSON генерируется `newId()`).
- `class OrderImportDraft { String? customer; int? guestCount; DateTime? eventDate;
  String comment; List<ImportedDishDraft> dishes; OrderImportSource source;
  List<String> warnings; }` + `copyWith`, `toJson`, `fromJson`.
- `fromJson` устойчив к вариантам ключей: `dishName`/`name`, `guestCount`/`guests`,
  `eventDate` (ISO или `dd.MM.yyyy`/`dd.MM.yy`), `pricePerPortion`/`price`,
  `portions`/`quantity`/`qty`; пустые/битые блюда пропускаются, отрицательные числа
  нормализуются в `null`/`0`, в `warnings` пишется причина.

**Ключевое ограничение `OrderDish`:** `OrderDish.fromJson` требует непустой `recipeId`,
поэтому для блюда без рецепта в `OrderDish.recipeId` пишется синтетический ID
`'custom:${dish.id}'` (никогда не пустая строка). Матчинг с рецептом — только по
существующему `recipe.id`.

**Фиксированные сигнатуры:**
- `Recipe? matchRecipeByName(String rawName, Iterable<Recipe> recipes)`
  (`lib/utils/dish_recipe_matcher.dart`).
- `BanquetOrder buildOrderDraftFromImport({required String id, required OrderImportDraft draft,
  required List<Recipe> recipes, required List<Product> products,
  required AppSettings settings, DateTime? now})` (`lib/utils/order_import_converter.dart`).
  Правила: рецепт берётся по `recipeId`, иначе подбирается `matchRecipeByName`; порции —
  `dish.portions > 0`, иначе `guestCount > 0 ? guestCount : 1`; выход — из рецепта, иначе
  `yieldGrams ?? 0`; цена — заданная `pricePerPortion >= 0`, иначе `recipe.salePrice > 0`,
  иначе `settings.salePriceFromCost(recipeCostPerPortion(...), category: recipe.category)`,
  иначе `0`; пустые имена блюд пропускаются; `status = OrderStatus.newOrder`,
  `eventDate = draft.eventDate ?? now ?? DateTime.now()`.
- `class QuickEstimateLine { recipeId, dishName, category, yieldGrams, portions,
  costPerPortion, pricePerPortion; getters foodCost, lineTotal; copyWith(...) }` и
  `class QuickEstimateSummary { List<QuickEstimateLine> lines; getters totalCost, totalRevenue,
  margin, foodCostPercent, totalWeightKg }` (`lib/utils/quick_estimate.dart`).
- `QuickEstimateLine quickEstimateLineFromRecipe({required Recipe recipe,
  required double portions, required Map<String, Recipe> recipes,
  required Map<String, Product> products, required AppSettings settings, DateTime? date})`;
  `List<QuickEstimateLine> quickEstimateLinesFromTemplate({required MenuTemplate template,
  required int guestCount, required Map<String, Recipe> recipes,
  required Map<String, Product> products, required AppSettings settings, DateTime? date})`.
- `Future<OrderImportDraft> parseOrderText(String text)`,
  `Future<OrderImportDraft> parseOrderImage(File image)`,
  `Future<OrderImportDraft> parseOrderXls(Uint8List bytes)` в `GeminiService`.
- `Future<OrderTableData> readOrderTable(Uint8List bytes, String fileName)`, где
  `OrderTableData { String text; }` (`lib/utils/order_table_reader.dart`); для `.xls` бросает
  `UnsupportedError`, для `.xlsx`/`.csv` возвращает TSV-текст (строки через `\t`, лист через
  `\n`) для передачи в `parseOrderText`.
- `showOrderFormSheet(BuildContext context, {BanquetOrder? order, BanquetOrder? draft}) ->
  Future<bool>`: `order == null || draft == null`; при `draft` форма предзаполняется его
  полями и при сохранении новый заказ получает `id` и `dishes`/`extraExpenses`/`comment` из
  `draft` (выбранные поля формы перезаписываются). Старый вызов `(context, order: ...)`
  работает без изменений.
- Экраны: `OrderImportScreen()` возвращает `Navigator.pop` со `String?` (id сохранённого
  заказа); `QuickEstimateScreen({String? initialTemplateId})`.
- `MenuTemplateCard({required MenuTemplate template, required VoidCallback onRename,
  required VoidCallback onDelete, required VoidCallback onCalculate})`.

---

## Карта веток (strict file isolation)

| Ветвь | Зона | Разрешённые файлы |
|---|---|---|
| A | Модели импорта, матчинг, конвертер | `lib/models/order_import_draft.dart`, `lib/utils/dish_recipe_matcher.dart`, `lib/utils/order_import_converter.dart`, `test/order_import_draft_test.dart` |
| B | Движок быстрого расчёта сметы | `lib/utils/quick_estimate.dart`, `test/quick_estimate_test.dart` |
| C | Gemini: разбор заказа из текста/фото/Excel | `lib/services/gemini_service.dart` |
| D | Локальное чтение `.xlsx`/`.csv` | `lib/utils/order_table_reader.dart`, `test/order_table_reader_test.dart` |
| E | Форма заказа: режим черновика | `lib/screens/order_form_sheet.dart`, `test/order_form_draft_test.dart` |
| F | Экраны импорта заказа | `lib/screens/orders/order_import_screen.dart`, `lib/screens/orders/order_import_review_screen.dart`, `lib/screens/orders/order_import_dish_editor.dart` |
| G | Экран быстрого калькулятора сметы | `lib/screens/estimates/quick_estimate_screen.dart`, `lib/screens/estimates/quick_estimate_line_tile.dart` |
| H | Точки входа в «Заказах» и «Шаблонах меню» | `lib/screens/orders_screen.dart`, `lib/screens/menu_templates_screen.dart`, `lib/screens/widgets/menu_template_card.dart` |

Ветви A–H независимы по файлам и запускаются параллельно. F зависит от контрактов A/C/D/E,
G — от B/E, H — от F/G; до интеграции допускаются ошибки отсутствующих импортов/типов.
Этап I — сборка, тесты и ревью после всех ветвей.

---

## Ветвь A — Модели импорта, матчинг и конвертер

### [x] A1. `OrderImportDraft` и `ImportedDishDraft` (CRITICAL)
- **Files:** `lib/models/order_import_draft.dart`
- **Что:** добавить enum источника, `ImportedDishDraft` и `OrderImportDraft` по контракту;
  устойчивый `fromJson` к вариантам ключей и датам, `toJson` в канонических ключах;
  `ImportedDishDraft.fromJson` генерирует `id` через `newId()` из `formatters.dart`, если
  его нет; фильтрация пустых/битых блюд и нормализация чисел.
- **Готово:** round-trip `toJson/fromJson` сохраняет поля; битый JSON не бросает исключение;
  `flutter analyze --no-pub lib/models/order_import_draft.dart`.

### [x] A2. Матчинг блюд на рецепты (CRITICAL)
- **Files:** `lib/utils/dish_recipe_matcher.dart`
- **Что:** реализовать `matchRecipeByName`: нормализация (`trim`, lower-case, `ё→е`, удаление
  пунктуации, схлопывание пробелов), сначала точное совпадение, затем вхождение строки или
  токенное пересечение (порог >= 0.6), детерминированный выбор лучшего кандидата; пустое имя
  и пустой список — `null`.
- **Готово:** «Салат Цезарь» находит «Цезарь с курицей»/«Салат Цезарь», разные блюда не
  склеиваются; `flutter analyze --no-pub lib/utils/dish_recipe_matcher.dart`.

### [x] A3. Конвертер черновика в `BanquetOrder` (CRITICAL)
- **Files:** `lib/utils/order_import_converter.dart`
- **Что:** реализовать `buildOrderDraftFromImport` строго по правилам контракта: подбор
  рецепта, выход/порции/цена, расчёт цены через `AppSettings` при отсутствии `salePrice`,
  синтетический `recipeId = 'custom:${dish.id}'` для несопоставленных блюд, экранирование
  невалидных чисел, `status = OrderStatus.newOrder`.
- **Готово:** результат проходит `toJson/fromJson` `BanquetOrder` без потери блюд (включая
  кастомные); `flutter analyze --no-pub lib/utils/order_import_converter.dart`.

### [x] A4. Unit-тесты модели, матчинга и конвертера (MAJOR)
- **Files:** `test/order_import_draft_test.dart`
- **Что:** тесты: устойчивый `fromJson` (алиасы ключей, даты, битые блюда); матчинг точный/
  нечёткий/отсутствующий; конвертер для сопоставленного блюда (цена/выход из рецепта,
  fallback цены по наценке), для кастомного (синтетический непустой `recipeId`, цена из
  черновика), дефолтные порции по гостям; round-trip заказа.
- **Готово:** `flutter test test/order_import_draft_test.dart` зелёный.

---

## Ветвь B — Движок быстрого расчёта сметы

### [x] B1. Позиция и итоги сметы (CRITICAL)
- **Files:** `lib/utils/quick_estimate.dart`
- **Что:** добавить `QuickEstimateLine` и `QuickEstimateSummary` с геттерами
  `foodCost`/`lineTotal`/`totalCost`/`totalRevenue`/`margin`/`foodCostPercent`/
  `totalWeightKg` (защита от `<= 0` и нефинитных значений — возвращать `0`);
  `quickEstimateLineFromRecipe`: себестоимость через `recipeCostPerPortion`, выход
  `recipe.outputWeightGrams`, цена `recipe.salePrice > 0` иначе
  `settings.salePriceFromCost(cost, category: recipe.category)`.
- **Готово:** расчёты соответствуют формулам `BanquetOrder`/`AppSettings`;
  `flutter analyze --no-pub lib/utils/quick_estimate.dart`.

### [x] B2. Построение позиций по шаблону (CRITICAL)
- **Files:** `lib/utils/quick_estimate.dart`
- **Что:** `quickEstimateLinesFromTemplate`: для каждого `MenuTemplateItem` найти рецепт,
  порции = `basePortions * guestCount / baseGuestsCount` (если оба > 0, иначе
  `basePortions`), отсутствующие рецепты пропускать без исключения; дата расчёта по
  умолчанию `DateTime.now()`.
- **Готово:** масштабирование порций и пропуск удалённых рецептов работают; дубликаты
  `recipeId` не теряются (каждая позиция шаблона сохраняется).

### [x] B3. Unit-тесты калькулятора (MAJOR)
- **Files:** `test/quick_estimate_test.dart`
- **Что:** тесты: себестоимость с простым продуктом и полуфабрикатом; цена из `salePrice` и
  fallback через наценку; итоги (маржа, фудкост %, вес, защита от нулевой выручки);
  масштабирование шаблона на гостей и пропуск отсутствующего рецепта.
- **Готово:** `flutter test test/quick_estimate_test.dart` зелёный.

---

## Ветвь C — Gemini: разбор заказа

### [x] C1. `parseOrderText` и `parseOrderImage` (CRITICAL)
- **Files:** `lib/services/gemini_service.dart`
- **Что:** добавить публичные методы по контракту. Общий промпт описывает JSON-схему
  `OrderImportDraft` (`customer`, `guestCount`, `eventDate`, `comment`, `dishes[]` с
  `name`/`portions`/`pricePerPortion`/`yieldGrams`) и правило «не выдумывать позиции».
  Текст — через `_textPart`, фото — через `_imagePart(image)`; отправка через существующий
  `_ask`; разбор через `_decodeJson` и `OrderImportDraft.fromJson`; выставить `source`
  (`text`/`photo`); при неразбираемом/пустом JSON бросать `GeminiException`.
- **Готово:** методы используют общий worker-паттерн и не дублируют HTTP-логику;
  `flutter analyze --no-pub lib/services/gemini_service.dart`.

### [x] C2. `parseOrderXls` (MAJOR)
- **Files:** `lib/services/gemini_service.dart`
- **Что:** добавить `parseOrderXls(Uint8List bytes)`: inline-часть
  `application/vnd.ms-excel` с base64 (по образцу `parsePriceXls`), тот же промпт/парсинг,
  `source = OrderImportSource.excel`, проверка лимита inline-байт и понятные ошибки.
- **Готово:** `.xls` проходит через Gemini без нового кода транспорта;
  `flutter analyze --no-pub lib/services/gemini_service.dart`.

---

## Ветвь D — Локальное чтение Excel/CSV

### [x] D1. `readOrderTable` (CRITICAL)
- **Files:** `lib/utils/order_table_reader.dart`
- **Что:** добавить `OrderTableData` и `Future<OrderTableData> readOrderTable(bytes, fileName)`:
  для `.xlsx` декодировать через `SpreadsheetDecoder` (по образцу `file_import_screen.dart`,
  в isolate/`compute` при необходимости), брать первый непустой лист и первые до 500 строк,
  склеивать ячейки через `\t`; для `.csv` декодировать UTF-8 (с fallback cp1251/локальной
  логикой как в существующем импорте), поддержать `,`/`;`/`\t`; для `.xls` бросать
  `UnsupportedError`; пустой результат — `FormatException`.
- **Готово:** `.xlsx` и `.csv` дают читаемый TSV-текст для `parseOrderText`; ошибки типизированы;
  `flutter analyze --no-pub lib/utils/order_table_reader.dart`.

### [x] D2. Unit-тесты чтения таблиц (MAJOR)
- **Files:** `test/order_table_reader_test.dart`
- **Что:** тесты: CSV с `,`/`;` и кириллицей; xlsx с несколькими листами/пустыми ячейками
  (минимальный xlsx создать через пакет `excel`); `.xls` → `UnsupportedError`; пустой файл →
  `FormatException`.
- **Готово:** `flutter test test/order_table_reader_test.dart` зелёный.

---

## Ветвь E — Форма заказа: режим черновика

### [x] E1. Параметр `draft` и предзаполнение (CRITICAL)
- **Files:** `lib/screens/order_form_sheet.dart`
- **Что:** расширить `showOrderFormSheet(context, {BanquetOrder? order, BanquetOrder? draft})`
  и `_OrderFormSheet`; `assert(order == null || draft == null)`. В `initState` брать данные
  из `order ?? draft` (заказчик, гости, дата, статус, предоплата). Шаблоны загружать только
  если `order == null && (draft == null || draft.dishes.isEmpty)`; если в `draft` уже есть
  блюда — вместо выбора шаблона показывать сводку «Блюд: N · гостей: M».
- **Готово:** старый вызов с `order:` работает как раньше; `draft` открывает форму с
  заполненными полями и не предлагает перезаписать блюда шаблоном;
  `flutter analyze --no-pub lib/screens/order_form_sheet.dart`.

### [x] E2. Сохранение черновика без потери данных (CRITICAL)
- **Files:** `lib/screens/order_form_sheet.dart`
- **Что:** в `_save`: для `existing` оставить `copyWith`; для нового заказа с `draft`
  использовать `draft.copyWith(...)` с полями формы, сохраняя `draft.id`, `dishes`,
  `extraExpenses`, `comment` (если шаблон был выбран при пустых блюдах — подставить
  `_dishesFromTemplate`). Валидацию заказчика/гостей и обработку ошибок не менять.
- **Готово:** сохранённый заказ имеет `id` черновика и все его блюда; повторное сохранение
  не дублирует заказ; `flutter analyze --no-pub lib/screens/order_form_sheet.dart`.

### [x] E3. Widget-тест режима черновика (MAJOR)
- **Files:** `test/order_form_draft_test.dart`
- **Что:** с in-memory `DatabaseService` открыть форму с `draft` (заполненные поля + блюда):
  проверить предзаполнение и скрытие выбора шаблона; ввести/подтвердить заказчика и гостей,
  сохранить — в БД один заказ с `id` черновика и блюдами; отдельно проверить, что старый
  сценарий `order: existing` сохраняет редактирование.
- **Готово:** `flutter test test/order_form_draft_test.dart` зелёный.

---

## Ветвь F — Экраны импорта заказа

### [x] F1. Экран выбора источника и распознавания (CRITICAL)
- **Files:** `lib/screens/orders/order_import_screen.dart`
- **Что:** `OrderImportScreen` (StatefulWidget, <=300 строк): три источника — «Текст»
  (многострочное поле + кнопка «Вставить» через `Clipboard.getData(Clipboard.kTextPlain)`),
  «Фото» (камера/галерея через `showScanSourceSheet`/`pickScanImage` из `image_pick.dart`),
  «Excel» (`FilePicker.platform.pickFiles` с `xlsx/xls/csv`, чтение `bytes` или `File(path)`).
  Ветвление: текст/фото → `GeminiService.parseOrderText/parseOrderImage`; `.xls` →
  `parseOrderXls`; `.xlsx/.csv` → `readOrderTable` → `parseOrderText`. Состояния `_busy`,
  защита от повторного нажатия, показ `GeminiException.message` через SnackBar, понятные
  ошибки файла/пустого текста. При успехе открыть `OrderImportReviewScreen(draft: ...)` и
  вернуть её `orderId` через `Navigator.pop`.
- **Готово:** все три источника доходят до экрана проверки; ошибки не оставляют экран в
  `_busy`; `flutter analyze --no-pub lib/screens/orders/order_import_screen.dart`.

### [x] F2. Экран проверки черновика (CRITICAL)
- **Files:** `lib/screens/orders/order_import_review_screen.dart`
- **Что:** `OrderImportReviewScreen({required OrderImportDraft draft})` (<=300 строк):
  редактируемые поля заказчика/гостей/даты/комментария (дата через `showDatePicker`);
  список блюд; при загрузке подставить `recipeId` через `matchRecipeByName`, если не задан;
  для несопоставленных показать предупреждение и позволить выбрать рецепт или оставить
  кастомным; добавить/удалить/изменить блюдо через `order_import_dish_editor.dart`.
  Кнопка «Оформить заказ»: проверить непустой список и имена, собрать
  `buildOrderDraftFromImport(id: newId(), ...)` с данными `DatabaseService`, открыть
  `showOrderFormSheet(context, draft: orderDraft)`; при `true` — `Navigator.pop(orderDraft.id)`.
- **Готово:** предупреждения видны, изменения влияют на итоговый заказ, отмена формы не
  сохраняет заказ; `flutter analyze --no-pub lib/screens/orders/order_import_review_screen.dart`.

### [x] F3. Редактор блюда импорта (MAJOR)
- **Files:** `lib/screens/orders/order_import_dish_editor.dart`
- **Что:** bottom sheet `showImportDishEditor(BuildContext, {ImportedDishDraft? initial,
  required List<Recipe> recipes, required int guestCount}) -> Future<ImportedDishDraft?>`
  (<=300 строк): имя, выбор рецепта из списка (поиск/простой список с текущим выбором),
  порции, цена за порцию (подставлять `recipe.salePrice`/выход при выборе), заметка;
  валидация имени и неотрицательных чисел; для кастомного блюда сохранять `recipeId = null`.
  Стиль проекта: скругления 12–16, отступы 8/16/24.
- **Готово:** выбор рецепта обновляет цену/выход, отмена возвращает `null`, ввод сохраняется;
  `flutter analyze --no-pub lib/screens/orders/order_import_dish_editor.dart`.

---

## Ветвь G — Экран быстрого калькулятора сметы

### [x] G1. Экран расчёта и выбор шаблона (CRITICAL)
- **Files:** `lib/screens/estimates/quick_estimate_screen.dart`,
  `lib/screens/estimates/quick_estimate_line_tile.dart`
- **Что:** `QuickEstimateScreen({String? initialTemplateId})` (StatefulWidget, <=300 строк
  вместе с вынесенной плиткой блюда): выбор шаблона из `DatabaseService.getMenuTemplates()`
  (если передан `initialTemplateId` — выбрать сразу), поле гостей (по умолчанию
  `baseGuestsCount` или 1), при смене шаблона/гостей пересчитывать порции от
  `basePortions` (ручные правки цены сохранять до смены шаблона). Строки — через
  `quickEstimateLinesFromTemplate`; `QuickEstimateLineTile` позволяет менять порции и цену
  за порцию, не пересоздавая контроллеры при каждом вводе. Карточка итогов:
  себестоимость, сумма для клиента, маржа, фудкост %, вес. Пустые состояния: нет шаблонов /
  в шаблоне нет валидных рецептов; предупреждение о пропущенных блюдах.
- **Готово:** итоги пересчитываются сразу после правок; стиль проекта и лимит ~300 строк
  соблюдены; `flutter analyze --no-pub lib/screens/estimates/quick_estimate_screen.dart
  lib/screens/estimates/quick_estimate_line_tile.dart`.

### [x] G2. Конвертация сметы в заказ (CRITICAL)
- **Files:** `lib/screens/estimates/quick_estimate_screen.dart`
- **Что:** кнопка «В заказ» активна при гостях >= 1 и непустом списке позиций: собрать
  `BanquetOrder(id: newId(), customer: '', guestCount: guests, eventDate: DateTime.now(),
  status: OrderStatus.newOrder, dishes: ...)` из текущих `QuickEstimateLine`, открыть
  `showOrderFormSheet(context, draft: draft)`. При `true` показать SnackBar «Заказ создан»
  и открыть `BanquetScreen(orderId: draft.id)`; при отмене остаться на калькуляторе.
  Дополнительных записей в БД до подтверждения формы нет.
- **Готово:** подтверждённая смета создаёт один заказ с актуальными порциями/ценами; отмена
  ничего не сохраняет; `flutter analyze --no-pub lib/screens/estimates/quick_estimate_screen.dart`.

---

## Ветвь H — Точки входа

### [x] H1. «Заказы»: импорт и калькулятор в шапке (CRITICAL)
- **Files:** `lib/screens/orders_screen.dart`
- **Что:** в `_buildHeader` добавить кнопку «Импорт заказа» (под/рядом с «Новый заказ»,
  стиль вторичной кнопки) → `_openOrderImport()`: `Navigator.push<String>` с
  `OrderImportScreen`; при непустом id показать SnackBar «Заказ создан из импорта» (список
  обновится через `DatabaseService`). В `AppBar.actions` добавить `IconButton` с иконкой
  калькулятора (`tooltip: 'Быстрый калькулятор сметы'`) → `QuickEstimateScreen()`, сохранив
  существующее меню «Шаблоны меню». Не менять поиск/фильтры/остальную логику.
- **Готово:** обе кнопки открывают нужные экраны, возврат из импорта обновляет список;
  `flutter analyze --no-pub lib/screens/orders_screen.dart`.

### [x] H2. «Шаблоны меню»: калькулятор и карточка шаблона (MAJOR)
- **Files:** `lib/screens/menu_templates_screen.dart`,
  `lib/screens/widgets/menu_template_card.dart`
- **Что:** вынести `_TemplateCard` в публичный `MenuTemplateCard` (перенести текущий вид
  карточки без изменения стиля, добавить колбэк `onCalculate` и иконку калькулятора с
  `tooltip: 'Рассчитать смету'`), чтобы `menu_templates_screen.dart` остался <=300 строк.
  В `AppBar.actions` добавить иконку калькулятора → `QuickEstimateScreen()`. На карточке
  `onCalculate` → `QuickEstimateScreen(initialTemplateId: template.id)`. Переименование и
  удаление сохранить.
- **Готово:** калькулятор открывается из шапки и из конкретного шаблона с выбранным
  шаблоном; переименование/удаление не сломаны; `flutter analyze --no-pub
  lib/screens/menu_templates_screen.dart lib/screens/widgets/menu_template_card.dart`.

---

## Этап I — Сборка / Интеграция (после A–H)

### [x] I1. Интеграционные widget-тесты сценариев (CRITICAL)
- **Files:** `test/quick_estimate_screen_test.dart`, `test/order_import_review_test.dart`
- **Что:** с in-memory `DatabaseService` и seed продуктов/рецептов/шаблона: (1) калькулятор —
  итоги себестоимости/выручки/маржи/фудкоста, изменение порций пересчитывает итоги, «В заказ»
  открывает форму, после ввода заказчика создаётся заказ с блюдами и ценой; (2) проверка
  импорта — черновик с сопоставленным и кастомным блюдом, предупреждение о кастомном,
  «Оформить заказ» → форма → в БД заказ с непустым `recipeId` у всех блюд и сохранёнными
  порциями/ценами. При необходимости точечно поправить UI-файлы F/G/H только по итогам тестов.
- **Готово:** `flutter test test/quick_estimate_screen_test.dart
  test/order_import_review_test.dart` зелёные.

### [x] I2. Финальная проверка и ревью стыковки (Обязательный этап)
- **Files:** без новых правок (только исправления по итогам ревью)
- **Что:** `flutter analyze --no-pub` по всем изменённым файлам A–H и новым тестам; запустить
  `flutter test test/order_import_draft_test.dart test/quick_estimate_test.dart
  test/order_table_reader_test.dart test/order_form_draft_test.dart
  test/quick_estimate_screen_test.dart test/order_import_review_test.dart
  test/banquet_estimate_test.dart`; проверить: новых зависимостей в `pubspec.yaml` нет;
  `OrderDish.recipeId` никогда не пустой (кастомные — `custom:<id>`); `showOrderFormSheet`
  обратно совместим; импорт и калькулятор не пишут заказ до подтверждения формы; файлы
  ветвей изолированы, UI-файлы ~<=300 строк, стиль 12–16/8/16/24; ручной smoke: кнопки
  входа из «Заказов» и «Шаблонов меню», сценарии текст/фото/Excel и «В заказ».
- **Готово:** 0 ошибок анализа, все перечисленные тесты зелёные; после закрытия всех пунктов —
  `STATUS: COMPLETED` в первой строке `PLAN.md`.
