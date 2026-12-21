STATUS: COMPLETED

# План: исправление находок аудита (краши, синхронизация, утечки, UI)

## Цель
Устранить подтверждённые аудитом runtime-риски, потери данных при синхронизации, утечки слушателей и UI-переполнения:
- безопасно разбирать ответы Gemini и данные облака/Hive без необработанных `TypeError`;
- не ронять запуск приложения при сбое инициализации Hive и не применять облачные данные частично;
- не терять локальные изменения при синхронизации и конфликте настроек;
- корректно снимать слушатели контроллеров и убрать overflow/битые ассеты в UI.

## Решения и ограничения
- Новые пакеты не подключать, `pubspec.yaml` не менять.
- Состояние только через `StatefulWidget` / `ValueNotifier` / встроенные средства Flutter.
- Правки точечные: в каждой ветви менять только файлы из её списка разрешённых.
- Не менять несвязанные экраны и чужие незакоммиченные файлы; коммит/пуш — только по отдельной просьбе.
- Ошибки формата ответа ИИ/облака переводить в понятные сообщения (`GeminiException`, `SyncResult` с ошибкой), не маскировать сетевой ошибкой и не оставлять экран в состоянии загрузки.
- Обратная совместимость: старые облачные данные без новых полей (`updatedAt` настроек) должны читаться без падения; существующие успешные сценарии не ломать.
- `flutter analyze --no-pub` запускать после каждой ветви. Полный `flutter test` / сборку запускать только по явной команде пользователя.

## Этап 1 — Критичные краши и целостность данных (ветви A и B параллельно)

### Ветвь A — Безопасный разбор Gemini и сканеров, overflow в сканере рецепта

Разрешённые файлы:
- `lib/services/gemini_service.dart`
- `lib/models/scan_results.dart`
- `lib/screens/scanner/recipe_scan_screen.dart`
- `lib/screens/scanner/receipt_scan_screen.dart`
- `test/scan_results_test.dart` (новый)

- [x] [A-1] `lib/services/gemini_service.dart` — убрать небезопасные `as Map` / `as List` / `as String` в разборе ответов Gemini:
  - `_decodeJson`: проверять, что `jsonDecode` вернул `Map`, а не только ловить ошибку декодирования;
  - `_ask`: проверять `body is Map`, `candidates is List` и непустой, `candidates.first is Map`, `content is Map?`, `parts is List`, элементы `parts` — `Map`, `text` — `String?`;
  - `_parseItems` и аналогичные методы (`scanReceipt`, `parsePriceXls`, `parsePriceText`, `categorizeProducts`, `scanKbju`, `scanRecipe`): проверять, что список/элементы имеют ожидаемые типы; невалидные элементы пропускать, ошибки `fromJson` переводить в `GeminiException`;
  - `_kbjuRetryReason` и `_httpError`: заменить касты на проверки типов, при неожиданной структуре корректно возвращать причину повтора/пустой detail без исключения;
  - все публичные методы разбора гарантированно выбрасывают только `GeminiException` при повреждённом ответе.
- [x] [A-2] `lib/models/scan_results.dart` — в `NormalizedIngredient.fromJson`, `NormalizationResult.fromJson`, `ScannedRecipe.fromJson` заменить `e as Map` / небезопасные списки на проверки `is Map`/`is List`; не-`Map` элементы пропускать, `candidates` собирать безопасно; привести обязательные поля к безопасному чтению.
- [x] [A-3] Обработка ошибок сканеров:
  - `lib/screens/scanner/recipe_scan_screen.dart` — в `_pickAndScan` ловить не только `GeminiException` (общий `catch`/`finally`), сбрасывать `_loading` в любом исходе, проверять `mounted` перед `setState`/`ScaffoldMessenger`; для не-`GeminiException` показывать понятное сообщение «Не удалось распознать рецепт…»;
  - `lib/screens/scanner/receipt_scan_screen.dart` — в `_recognize` аналогично ловить общие исключения, сбрасывать `_loading` и показывать сообщение, не оставлять бесконечный индикатор; проверить `mounted` после `await`.
- [x] [A-4] `lib/screens/scanner/recipe_scan_screen.dart` — устранить overflow:
  - итоговую строку «Себестоимость порции / Цена продажи» (`354-377`) перестроить на `Wrap`/две строки или обернуть тексты/суммы в `Flexible` с `overflow: TextOverflow.ellipsis`;
  - статус ингредиента (`Row(mainAxisSize: min)` с `Text`, `452-469`) обернуть текст в `Flexible`, чтобы длинное название продукта обрезалось, а не переполняло строку.
- [x] [A-5] `test/scan_results_test.dart` — добавить unit-тесты `fromJson` для `NormalizationResult`, `NormalizedIngredient`, `ScannedRecipe`, `ScannedItem`: корректные данные, не-`Map` элементы, отсутствующие/неожиданные поля — без `TypeError`.
- [x] [A-6] Проверка ветви: `flutter analyze --no-pub lib/services/gemini_service.dart lib/models/scan_results.dart lib/screens/scanner/recipe_scan_screen.dart lib/screens/scanner/receipt_scan_screen.dart test/scan_results_test.dart`. (Запуск `test/scan_results_test.dart` — по команде пользователя.)

### Ветвь B — Устойчивость запуска БД, моделей, слияния и синхронизации

Разрешённые файлы:
- `lib/main.dart`
- `lib/data/database_service.dart`
- `lib/models/product.dart`
- `lib/models/recipe.dart`
- `lib/models/banquet_order.dart`
- `lib/models/app_settings.dart`
- `lib/services/sync_service.dart`
- `test/sync_service_test.dart`
- `test/storage_robustness_test.dart` (новый)

- [x] [B-1] Безопасная инициализация Hive:
  - в `DatabaseService.init` обернуть открытие боксов/загрузку норм/сид в `try/catch`; при ошибке закрывать уже открытые боксы, сбрасывать ссылки и `_initialized = false`, пробрасывать ошибку;
  - учитывать открытые боксы отдельным списком/полями и добавить `Future<void> close()` для безопасного закрытия и сброса состояния (для повторной инициализации/тестов);
  - в `lib/main.dart` обернуть `await DatabaseService.instance.init()` в `try/catch`, не падать до `runApp`: при сбое показывать аварийный экран с понятным текстом (и, при возможности, кнопкой повторной инициализации) вместо краша приложения.
- [x] [B-2] Безопасное чтение моделей и записей:
  - `Product.fromJson`, `Recipe.fromJson`, `RecipeIngredient.fromJson`, `BanquetOrder.fromJson`, `OrderDish.fromJson`: валидировать обязательные `id`/`productId`/`recipeId` как непустые `String`; при неверном типе/отсутствии выбрасывать `FormatException` (а не `TypeError`); вложенные `ingredients`/`dishes` фильтровать от не-`Map` элементов, невалидные вложенные записи пропускать;
  - `DatabaseService.getProducts()`, `getRecipes()`, `getOrders()` (и точечные getters): перехватывать `FormatException` по каждой записи, пропускать повреждённую запись и возвращать остальные, не роняя весь список.
- [x] [B-3] Атомарное слияние и конфликт настроек:
  - `AppSettings`: добавить `DateTime? updatedAt` (сериализация/десериализация, обратная совместимость со старыми JSON); в `DatabaseService.saveSettings` обновлять `updatedAt` при пользовательских изменениях, но не при служебной отметке синхронизации (добавить параметр/отдельный метод, например `touch: false`);
  - в `SyncService._markSynced` не менять пользовательский `updatedAt` настроек;
  - `DatabaseService.mergeAll`: сначала разобрать и провалидировать все боксы и настройки, затем записывать; невалидные записи пропускать, не роняя слияние; при ошибке записи не оставлять частично применённые данные (предварительные снимки/откат уже изменённых боксов);
  - в `mergeAll` настройки применять только если облачные новее локальных по `updatedAt` (старый облачный payload без `updatedAt` не должен затирать локальные настройки, если у локальных есть `updatedAt`); `lastSyncAt` обновлять только вперёд; сохранить правила для списков категорий.
- [x] [B-4] `lib/services/sync_service.dart`:
  - `download()`: отделить ошибки декодирования/формата от сети; проверять `decoded is List`, первый элемент `is Map`, `payload is Map`; при неверной структуре возвращать `_fail('В облаке поврежденный формат данных.')`, не писать «Нет подключения к Supabase»;
  - не терять локальные изменения во время синхронизации: добавить флаг отложенной загрузки; в `_onLocalChanged` при `_busy` (и не при `_applyingRemote`) запоминать необходимость повторной синхронизации, а после `_end()` запускать отложенную загрузку/таймер, если синхронизация включена и аккаунт настроен; очищать флаг в `dispose`;
  - исключить ложные срабатывания от `_markSynced`/`mergeAll` (учёт `_applyingRemote` и `touch: false`).
- [x] [B-5] Тесты:
  - в `test/sync_service_test.dart` добавить проверки: повреждённый JSON/неожиданная структура ответа download → ошибка формата, не сетевая; локальное изменение во время `_busy` не теряется и запускает повторную загрузку; настройки не перезаписываются более старым облачным payload;
  - `test/storage_robustness_test.dart` — слияние с повреждённой записью не роняет остальные, `mergeAll` не применяет частично при ошибке, `updatedAt` настроек сохраняется/сравнивается, `init`/`close` не оставляют открытые боксы при сбое.
- [x] [B-6] Проверка ветви: `flutter analyze --no-pub lib/main.dart lib/data/database_service.dart lib/models/product.dart lib/models/recipe.dart lib/models/banquet_order.dart lib/models/app_settings.dart lib/services/sync_service.dart test/sync_service_test.dart test/storage_robustness_test.dart`. (Тесты — по команде пользователя.)

## Этап 2 — Логика/утечки и мелкие UI-недочёты (ветви C и D параллельно после этапа 1)

### Ветвь C — Снятие слушателей контроллеров

Разрешённые файлы:
- `lib/screens/product_edit_screen.dart`
- `lib/screens/recipe_edit_screen.dart`

- [x] [C-1] `lib/screens/product_edit_screen.dart` — перед `dispose()` каждого контроллера из списка (у которых добавлялся `_recalc` в `initState`) вызывать `removeListener(_recalc)`; затем `dispose()`. Не менять поведение полей и расчётов.
- [x] [C-2] `lib/screens/recipe_edit_screen.dart` — в `dispose()` перед `draft.dispose()` для каждого черновика снимать `draft.grossCtrl.removeListener(_recalc)`; сохранить снятие слушателя в `_removeIngredient`. При необходимости вынести общий приватный helper, не создавая дублирования.
- [x] [C-3] Проверка ветви: `flutter analyze --no-pub lib/screens/product_edit_screen.dart lib/screens/recipe_edit_screen.dart`.

### Ветвь D — UI overflow и запасное изображение

Разрешённые файлы:
- `lib/screens/cookbook_screen.dart`
- `lib/screens/auth/auth_screen.dart`

- [x] [D-1] `lib/screens/cookbook_screen.dart` — в карточке рецепта (`Row` с бейджем категории, `320-348`) ограничить бейдж по ширине (`Flexible`/`ConstrainedBox`) и задать `Text` `maxLines: 1`, `overflow: TextOverflow.ellipsis` (либо перейти на `Wrap`), чтобы длинная категория не вызывала горизонтальный overflow.
- [x] [D-2] `lib/screens/auth/auth_screen.dart` — для `Image.asset('assets/icon/app_icon.png', ...)` (`387-392`) добавить `errorBuilder` с запасным `Icon`/контейнером в стиле экрана, чтобы отсутствие/повреждение ассета не показывало ошибку загрузки.
- [x] [D-3] Проверка ветви: `flutter analyze --no-pub lib/screens/cookbook_screen.dart lib/screens/auth/auth_screen.dart`.

## Этап 3 — Интеграция и проверка

Разрешённые файлы: только `PLAN.md` и точечные правки в файлах ветвей A–D в рамках устранения конфликтов интеграции.

- [x] [I-1] Проверить стыковку ветвей A–D (нет конфликтующих изменений, общие контракты `GeminiException`/`FormatException`/`updatedAt` настроек согласованы); при параллельной работе ветви не редактируют `PLAN.md`.
- [x] [I-2] `flutter analyze --no-pub` по проекту — 0 issues.
- [x] [I-3] По отдельной команде пользователя: `flutter test` — все существующие и новые тесты зелёные (включая `test/widget_test.dart`, `test/sync_service_test.dart`, `test/scan_results_test.dart`, `test/storage_robustness_test.dart`).
- [x] [I-4] После выполнения всех пунктов и успешных проверок отметить их `- [x]` и заменить первую строку на `STATUS: COMPLETED`.

## Критерии приёмки
- Ответ Gemini с неожиданным типом `candidates`/`parts`/`items`/элемента списка не вызывает необработанный `TypeError`, а даёт `GeminiException`; сканеры сбрасывают индикатор загрузки и показывают понятную ошибку при любом сбое.
- Сбой инициализации Hive не роняет приложение до `runApp`, уже открытые боксы закрываются; повторный `init`/`close` корректен.
- Повреждённая запись в Hive/облаке с неверным `id`/`recipeId` не роняет загрузку всего списка; `mergeAll` не оставляет частично применённых данных и не затирает более новые настройки старыми.
- `download()` различает ошибку формата и сетевую ошибку; локальные изменения, сделанные во время активной синхронизации, не теряются и приводят к повторной загрузке.
- В `product_edit_screen` и `recipe_edit_screen` слушатели снимаются до `dispose` контроллеров.
- Длинная категория в карточке рецепта и итоговые суммы/статус в сканере рецепта не вызывают overflow; отсутствие `app_icon.png` не ломает экран входа.
- `flutter analyze --no-pub` по проекту проходит без ошибок; новые и существующие тесты (по команде пользователя) зелёные.

## Вне рамок
- Новые пакеты, смена архитектуры состояния, переписывание несвязанных экранов.
- Правки `docs/confirm.html`, `docs/reset-password.html`, `pubspec.yaml` и прочих файлов, не входящих в разрешённые списки ветвей.
- Изменение сетевых контрактов Supabase/Gemini API и ключей.
