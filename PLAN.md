# PLAN: BanquetOS — развитие продукта, Этапы 1–4

STATUS: IN PROGRESS

> Роадмап из четырёх этапов и финальной интеграции. Каждая ветвь изолирована списком разрешённых файлов; новые файлы перечислены явно. Ветви с пересекающимися файлами выполнять последовательно. В конце — обязательная проверка `flutter analyze --no-pub` по изменённым файлам и этап «Сборка / Интеграция».

## Этап 1 — Дашборд, CTA, дубликат заказа, мелкие баги и правило дублей продуктов

### Ветвь 1.1 — Ядро сопоставления продуктов и сохранение

- [x] [plan1.1] Ввести единое правило идентичности продукта: `normalizeName` (точное совпадение) → `findProductByCanonicalName` (каноническое имя) → `matchProductsByName` (fuzzy). Fuzzy-объединение разрешать только при `score >= 0.85` и однозначном отрыве от второго кандидата; при неоднозначности не объединять и создавать/оставлять отдельную запись. Цена — атрибут, не часть ключа. Реализовать helper в `lib/utils/product_dedupe.dart` и подключить к `lib/data/database_service.dart`.
- [x] [plan1.2] При совпадении не создавать новый `Product`: обновлять цену только если новое значение валидно и `> 0` (никогда не перезаписывать цену на 0); не перезаписывать ручные `gross`/`netto`; сохранять существующий `id` (ссылки рецептов/заказов не ломать). Эталонные продукты `ref_*` с `price == 0` сопоставлять по тому же каскаду и обновлять им цену.
- Разрешённые файлы: `lib/utils/product_dedupe.dart` (новый), `lib/data/database_service.dart`.
- Проверка: `flutter analyze --no-pub lib/utils/product_dedupe.dart`, `flutter analyze --no-pub lib/data/database_service.dart`.
- Зависимости: от `plan1.1`–`plan1.2` зависят `1.2`, `1.3`, `3.2`.

### Ветвь 1.2 — Скан, импорт и пакетный предпросмотр

- [x] [plan1.3] Перевести `saveScannedItems` (`lib/widgets/scan_items_preview.dart:61-169`) на каскад `plan1.1` вместо сравнения только по точному `normalizeName`; не плодить визуальные дубли из-за отличающейся цены.
- [x] [plan1.4] В пакетной дедупликации предпросмотра (`_appendItems`, `lib/widgets/scan_items_preview.dart:297-311`) применять тот же каскад и те же правила обновления цены/неперезаписи ручных брутто/нетто.
- Разрешённые файлы: `lib/widgets/scan_items_preview.dart`.
- Проверка: `flutter analyze --no-pub lib/widgets/scan_items_preview.dart`.
- Зависимости: требует `1.1`.

### Ветвь 1.3 — Разбор накопленных дублей и тесты

- [x] [plan1.5] Отдельная операция слияния существующих дублей (не на горячем пути импорта): подтверждение в UI, выбор основной записи, переназначение `productId` во всех сохранённых ссылках (ингредиенты `RecipeIngredient`, алиасы ингредиентов `ingredient_aliases`, черновики/заказы при наличии), пересчёт флагов проверки цен, удаление/томбстоун поглощённых записей. Импорт/бэкап по-прежнему объединяют только по `id`.
- [x] [plan1.6] Экран/шит слияния дублей с предпросмотром пар и явным подтверждением; точка входа из `products_screen.dart`.
- [x] [plan1.7] Тесты `test/product_dedupe_test.dart`: разные цены не создают дубль; нормализация пунктуации/`normalizeForMatch`; fuzzy при `score >= 0.85`; неоднозначный fuzzy не объединяется; цена 0 не затирает существующую; эталонный `ref_*` обновляет цену. Существующий `test/product_name_match_test.dart` не менять (пороги 0.85/0.50 сохраняются).
- Разрешённые файлы: `lib/data/database_service.dart`, `lib/utils/product_dedupe.dart`, `lib/screens/product_merge_screen.dart` (новый), `lib/screens/products_screen.dart`, `test/product_dedupe_test.dart` (новый), `test/product_name_match_test.dart` (только чтение/проверка).
- Проверка: `flutter analyze --no-pub lib/data/database_service.dart`, `flutter analyze --no-pub lib/screens/product_merge_screen.dart`, `flutter analyze --no-pub test/product_dedupe_test.dart`.
- Зависимости: требует `1.1`, `1.2`.

### Ветвь 1.4 — Мини-дашборд на вкладке заказов

- [x] [plan1.8] Вынести компактный дашборд в `lib/widgets/orders_dashboard.dart` (ближайшие заказы, количество/суммы, загрузка на неделю) и встроить в верхнюю часть вкладки заказов (`lib/screens/orders_screen.dart:70-175`).
- [x] [plan1.9] Минимальный pull-to-refresh и аккуратные skeleton/пустые состояния дашборда без новых зависимостей.
- Разрешённые файлы: `lib/widgets/orders_dashboard.dart` (новый), `lib/screens/orders_screen.dart`.
- Проверка: `flutter analyze --no-pub lib/widgets/orders_dashboard.dart`, `flutter analyze --no-pub lib/screens/orders_screen.dart`.
- Зависимости: от `plan1.8` зависит календарь `plan2.5`; `orders_screen.dart` далее меняется в `1.5`, `1.6` — последовательно.

### Ветвь 1.5 — CTA в пустых состояниях

- [x] [plan1.10] Добавить общий виджет CTA (`lib/widgets/empty_state_cta.dart`) и осмысленные действия в пустых состояниях: заказы (`orders_screen.dart:344-384`), кулинарная книга (`cookbook_screen.dart:254-287`), продукты (`products_screen.dart:257-289`), шаблоны меню (`menu_templates_screen.dart:114-145`). Действия: создать заказ, добавить продукт/рецепт/шаблон.
- Разрешённые файлы: `lib/widgets/empty_state_cta.dart` (новый), `lib/screens/orders_screen.dart`, `lib/screens/cookbook_screen.dart`, `lib/screens/products_screen.dart`, `lib/screens/menu_templates_screen.dart`.
- Проверка: `flutter analyze --no-pub lib/widgets/empty_state_cta.dart`, `flutter analyze --no-pub lib/screens/orders_screen.dart`.
- Зависимости: выполнять после `1.4` (общий `orders_screen.dart`).

### Ветвь 1.6 — Повтор банкета / дубликат заказа

- [x] [plan1.11] Добавить копирование заказа на основе `BanquetOrder.copyWith` (`lib/models/banquet_order.dart:311-356`): новый `id`, статус черновика/нового заказа, сохранение через `saveOrder` (`lib/data/database_service.dart:1048-1057`). Обязательно дать выбрать новую дату и число гостей; не копировать слепо дату события.
- [x] [plan1.12] UI «Повторить банкет» в карточке заказа/`orders_screen.dart` и на экране банкета (`banquet_screen.dart`) с шитом `lib/widgets/duplicate_order_sheet.dart` (дата, гости, подтверждение).
- Разрешённые файлы: `lib/models/banquet_order.dart`, `lib/data/database_service.dart`, `lib/widgets/duplicate_order_sheet.dart` (новый), `lib/screens/banquet_screen.dart`, `lib/screens/orders_screen.dart`.
- Проверка: `flutter analyze --no-pub lib/widgets/duplicate_order_sheet.dart`, `flutter analyze --no-pub lib/screens/banquet_screen.dart`.
- Зависимости: выполнять после `1.4`, `1.5`; `banquet_order.dart` далее меняется в `1.7` — последовательно.

### Ветвь 1.7 — Потеря комментария блюда при импорте заказа

- [x] [plan1.13] Добавить необязательное поле `note` в `OrderDish` (`lib/models/banquet_order.dart`) с обратной совместимостью JSON.
- [x] [plan1.14] Переносить `note` из `ImportedDishDraft` (`lib/models/order_import_draft.dart`) в `OrderDish` через `lib/utils/order_import_converter.dart`; показывать/редактировать комментарий на шаге проверки импорта. Тест `test/order_import_converter_test.dart` на сохранение комментария.
- Разрешённые файлы: `lib/models/banquet_order.dart`, `lib/models/order_import_draft.dart`, `lib/utils/order_import_converter.dart`, `lib/screens/orders/order_import_dish_editor.dart`, `lib/screens/orders/order_import_review_screen.dart`, `test/order_import_converter_test.dart` (новый).
- Проверка: `flutter analyze --no-pub lib/utils/order_import_converter.dart`, `flutter analyze --no-pub test/order_import_converter_test.dart`.
- Зависимости: выполнять после `1.6` (`banquet_order.dart`).

### Ветвь 1.8 — Мелкие баги: TODO и неиспользуемый экран

- [x] [plan1.15] Закрыть TODO в `lib/screens/product_edit_screen.dart:53-56`: использовать существующий `_processingVariant` для корректной обработки очищенного/неочищенного веса и цены.
- [x] [plan1.16] Удалить неиспользуемый `lib/screens/placeholder_screen.dart` после проверки отсутствия импортов/маршрутов (если экран нужен — явно подключить и описать назначение).
- Разрешённые файлы: `lib/screens/product_edit_screen.dart`, `lib/screens/placeholder_screen.dart`.
- Проверка: `flutter analyze --no-pub lib/screens/product_edit_screen.dart`.
- Зависимости: нет; `product_edit_screen.dart` далее меняется в `2.2`, `3.3` — последовательно.

### Ветвь 1.9 — Токены цветов и правило теней

- [x] [plan1.17] Вынести захардкоженные цвета навигации/AppBar в `AppColors`/токены темы (`lib/core/widgets/nav_icons.dart:19-28`, `lib/theme/app_theme.dart:292-298`).
- [x] [plan1.18] Устранить противоречие «без теней» vs `card elevation`: выбрать одно правило (рекомендуется плоские карточки с тонкой рамкой и без `elevation`, либо единый мягкий shadow-токен) и зафиксировать его в теме и комментарии.
- Разрешённые файлы: `lib/core/widgets/nav_icons.dart`, `lib/theme/app_theme.dart`.
- Проверка: `flutter analyze --no-pub lib/core/widgets/nav_icons.dart`, `flutter analyze --no-pub lib/theme/app_theme.dart`.
- Зависимости: основа для `2.1`–`2.3`.

## Этап 2 — Тёмная тема и календарь

### Ветвь 2.1 — Основа тёмной темы

- [x] [plan2.1] В `lib/theme/app_theme.dart` добавить `AppTheme.dark` и семантические токены `AppColors`/`ThemeExtension` (фон, карточка, границы, текст, акцент, danger, статусы) для светлой и тёмной схем.
- [x] [plan2.2] В `lib/main.dart` подключить `theme`, `darkTheme`, `themeMode`; иконки status bar подбирать по яркости темы. Настройку «Светлая/Тёмная/Системная» хранить в `AppSettings` (Hive `settings`, без новой зависимости) и показывать переключатель в `settings_screen.dart`.
- Разрешённые файлы: `lib/theme/app_theme.dart`, `lib/main.dart`, `lib/models/app_settings.dart`, `lib/data/database_service.dart`, `lib/screens/settings_screen.dart`.
- Проверка: `flutter analyze --no-pub lib/theme/app_theme.dart`, `flutter analyze --no-pub lib/main.dart`, `flutter analyze --no-pub lib/models/app_settings.dart`.
- Зависимости: требует `1.9`; `app_settings.dart`/`settings_screen.dart` далее меняются в `4.3`, `4.5` — последовательно.

### Ветвь 2.2 — Аудит тёмной темы: экраны и виджеты

- [x] [plan2.3] Заменить хардкод `AppColors.*`/`Colors.white`/`Color(0x...)` на тему/расширение и корректные токены в `lib/widgets` и `lib/screens` (включая подпапки `auth/`, `estimates/`, `import/`, `orders/`, `scanner/`, `widgets/`). PDF-генераторы в `lib/utils/` не трогать.
- [x] [plan2.4] Проверить контраст текста/иконок и состояние disabled/ошибок в тёмной теме; новые вспомогательные виджеты при необходимости перечислить в отчёте.
- Разрешённые файлы: файлы в `lib/widgets/` (`app_logo.dart`, `auth_status_body.dart`, `auth_status_card.dart`, `backup_export_controls.dart`, `banquet_pattern_background.dart`, `category_manager_sheet.dart`, `clock_tampered_banner.dart`, `delete_account_dialog.dart`, `order_extra_expenses_section.dart`, `product_picker.dart`, `product_row.dart`, `product_save_bar.dart`, `recipe_ingredient_picker.dart`, `scan_batch_failures_card.dart`, `scan_items_preview.dart`, `scan_loading.dart`, `sync_onboarding_card.dart`, `trial_banner.dart`), файлы в `lib/screens/` и подпапках (`lib/screens/**`), `lib/theme/app_theme.dart`, новые `lib/theme/theme_extensions.dart` (если нужен).
- Проверка: `flutter analyze --no-pub` по каждому изменённому файлу `lib/widgets/*.dart` и `lib/screens/**/*.dart`.
- Зависимости: требует `2.1`; пересекается с `1.7`, `1.8` по экранам — выполнять после них либо аккуратно rebase-ить.

### Ветвь 2.3 — Календарь событий и загрузки

- [x] [plan2.5] Утилита `lib/utils/calendar_events.dart`: выборка заказов на выбранный день/неделю по дате события (`BanquetOrder`, поля даты `:214-216`), список ближайших событий, расчёт загрузки кухни/заготовок на основе `lib/utils/prep_list.dart`.
- [x] [plan2.6] UI `lib/screens/calendar_screen.dart` + `lib/widgets/event_calendar.dart`: день/неделя, ближайшие заказы, нагрузка заготовок; переход к заказу. Точка входа из `main_screen.dart`/дашборда `orders_dashboard.dart`/`orders_screen.dart`.
- [x] [plan2.7] Тест `test/calendar_events_test.dart`: границы дня/недели, пустой день, корректная агрегация загрузки заготовок.
- Разрешённые файлы: `lib/utils/calendar_events.dart` (новый), `lib/widgets/event_calendar.dart` (новый), `lib/screens/calendar_screen.dart` (новый), `lib/screens/main_screen.dart`, `lib/screens/orders_screen.dart`, `lib/widgets/orders_dashboard.dart`, `test/calendar_events_test.dart` (новый).
- Проверка: `flutter analyze --no-pub lib/utils/calendar_events.dart`, `flutter analyze --no-pub lib/screens/calendar_screen.dart`, `flutter analyze --no-pub test/calendar_events_test.dart`.
- Зависимости: требует `1.4` (дашборд) и `2.1` (токены темы); `orders_screen.dart` должен быть после `1.5`/`1.6`.

## Этап 3 — История цен

### Ветвь 3.1 — Модель и хранилище истории цен

- [x] [plan3.1] Создать `lib/models/price_history_entry.dart`: `productId`, `date`, `oldPrice`, `newPrice`, `priceBase`, `unit`, опциональные `source`/`supplier`, сериализация JSON.
- [x] [plan3.2] Хранить историю в отдельном Hive-box `price_history` с tombstone-поддержкой в `lib/data/database_service.dart`; в бэкапе/экспорте добавить необязательное поле верхнего уровня `priceHistory` (старые бэкапы без поля читаются, старый формат не ломается). Описать формат в отчёте ветви.
- Разрешённые файлы: `lib/models/price_history_entry.dart` (новый), `lib/data/database_service.dart`.
- Проверка: `flutter analyze --no-pub lib/models/price_history_entry.dart`, `flutter analyze --no-pub lib/data/database_service.dart`.
- Зависимости: требует `1.1` (для привязки к сохранению продукта).

### Ветвь 3.2 — Запись изменений цены

- [x] [plan3.3] Записывать `PriceHistoryEntry` в `saveProduct`, `saveProducts`, при импорте/скане (`saveScannedItems`) только при реальном изменении цены и валидной новой цене `> 0`; не писать запись при той же цене или нулевой/некорректной цене. Сохранять источник (`scan`, `manual`, `import`, опционально поставщик).
- Разрешённые файлы: `lib/data/database_service.dart`, `lib/widgets/scan_items_preview.dart`.
- Проверка: `flutter analyze --no-pub lib/data/database_service.dart`, `flutter analyze --no-pub lib/widgets/scan_items_preview.dart`.
- Зависимости: требует `3.1`, `1.1`, `1.2`.

### Ветвь 3.3 — UI истории цен и индикатор роста

- [x] [plan3.4] Шит/экран истории цены (`lib/widgets/price_history_sheet.dart`) с открытием из карточки/редактирования продукта: список дат, старая/новая цена, база/единица, источник; пустое состояние.
- [x] [plan3.5] Индикатор роста цены (`lib/widgets/price_growth_badge.dart`) в строке продукта: процент последнего изменения и подсветка по порогу; интеграция в `product_row.dart`/`products_screen.dart`/`product_edit_screen.dart`.
- Разрешённые файлы: `lib/widgets/price_history_sheet.dart` (новый), `lib/widgets/price_growth_badge.dart` (новый), `lib/widgets/product_row.dart`, `lib/screens/products_screen.dart`, `lib/screens/product_edit_screen.dart`.
- Проверка: `flutter analyze --no-pub lib/widgets/price_history_sheet.dart`, `flutter analyze --no-pub lib/widgets/price_growth_badge.dart`, `flutter analyze --no-pub lib/screens/products_screen.dart`.
- Зависимости: требует `3.2`; `product_edit_screen.dart` после `1.8`, `2.2`; `products_screen.dart` после `1.3`, `1.5`, `2.2`.

### Ветвь 3.4 — Бэкап, синхронизация и лимит 2 МБ

- [x] [plan3.6] Включить `priceHistory` в экспорт/импорт бэкапа с обратной совместимостью; не применять служебные поля синхронизации из чужого бэкапа.
- [x] [plan3.7] Синхронизировать историю с учётом tombstone и лимита payload ~2 МБ: батчи/частичная выгрузка, при переполнении не блокировать остальные данные (ограничивать/выгружать самые свежие записи, логировать усечение).
- Разрешённые файлы: `lib/data/database_service.dart`, `lib/services/sync_service.dart`, `lib/widgets/backup_export_controls.dart`.
- Проверка: `flutter analyze --no-pub lib/services/sync_service.dart`, `flutter analyze --no-pub lib/widgets/backup_export_controls.dart`.
- Зависимости: требует `3.1`, `3.2`.

### Ветвь 3.5 — Тесты истории цен

- [x] [plan3.8] Тест `test/price_history_test.dart`: запись только при изменении цены; нулевая/некорректная цена не пишет; совместимость бэкапа без `priceHistory`; tombstone при удалении/синхронизации; лимит выгрузки.
- Разрешённые файлы: `test/price_history_test.dart` (новый).
- Проверка: `flutter analyze --no-pub test/price_history_test.dart`.
- Зависимости: требует `3.1`–`3.4`.

## Этап 4 — Склад, брендирование документов, команда

### Ветвь 4.1 — Склад: модели и движения

- [x] [plan4.1] Создать `InventoryItem` и `StockMovement` (`lib/models/inventory_item.dart`, `lib/models/stock_movement.dart`): приход/расход/списание, остаток, единица, дата, комментарий, связь с закупкой/поставщиком.
- [x] [plan4.2] В `lib/data/database_service.dart` добавить Hive-box остатков/движений и атомарные операции сохранения движения с пересчётом остатка (без отрицательных остатков либо с явным предупреждением), tombstone/бэкап-совместимость. Тест `test/stock_movement_test.dart`.
- Разрешённые файлы: `lib/models/inventory_item.dart` (новый), `lib/models/stock_movement.dart` (новый), `lib/data/database_service.dart`, `test/stock_movement_test.dart` (новый).
- Проверка: `flutter analyze --no-pub lib/models/stock_movement.dart`, `flutter analyze --no-pub lib/data/database_service.dart`, `flutter analyze --no-pub test/stock_movement_test.dart`.
- Зависимости: требует `3.1` (общий паттерн хранения); от `4.1` зависят `4.2`.

### Ветвь 4.2 — Склад: UI и связь с закупкой

- [x] [plan4.3] Экран `lib/screens/warehouse_screen.dart`: остатки, поиск/фильтр по категориям, история движений, пустое состояние; точка входа из `main_screen.dart`.
- [x] [plan4.4] Шит `lib/widgets/stock_movement_sheet.dart` для прихода/расхода/списания с валидацией; в `purchase_list_screen.dart` действие «Оприходовать» создаёт приход по позициям закупки (связь с заказом/поставщиком).
- Разрешённые файлы: `lib/screens/warehouse_screen.dart` (новый), `lib/widgets/stock_movement_sheet.dart` (новый), `lib/screens/main_screen.dart`, `lib/screens/purchase_list_screen.dart`.
- Проверка: `flutter analyze --no-pub lib/screens/warehouse_screen.dart`, `flutter analyze --no-pub lib/widgets/stock_movement_sheet.dart`, `flutter analyze --no-pub lib/screens/purchase_list_screen.dart`.
- Зависимости: требует `4.1`; `main_screen.dart` после `2.3`.

### Ветвь 4.3 — Брендирование: настройки компании

- [x] [plan4.5] Расширить `AppSettings` полями компании (название, адрес, телефон, email, логотип) с обратной совместимостью JSON/Hive; UI-секция в `settings_screen.dart` (выбор логотипа существующим `image_picker`, превью, очистка).
- [x] [plan4.6] Хранить/экспортировать логотип безопасно (путь/копия в документах приложения или base64 с ограничением размера), не ломая существующие бэкапы.
- Разрешённые файлы: `lib/models/app_settings.dart`, `lib/data/database_service.dart`, `lib/screens/settings_screen.dart`, `lib/widgets/branding_settings_section.dart` (новый).
- Проверка: `flutter analyze --no-pub lib/models/app_settings.dart`, `flutter analyze --no-pub lib/widgets/branding_settings_section.dart`, `flutter analyze --no-pub lib/screens/settings_screen.dart`.
- Зависимости: выполнять после `2.1` (общие `app_settings.dart`/`settings_screen.dart`).

### Ветвь 4.4 — Брендирование: шапки документов

- [x] [plan4.7] Добавить шапку компании/логотип в PDF и текст документов: смета (`banquet_estimate_pdf.dart`, `banquet_estimate.dart`), закупка (`purchase_pdf.dart`), задание кухни (`kitchen_task_pdf.dart`, `kitchen_task.dart`), при необходимости чек-лист заготовок (`prep_list_export.dart`). Использовать данные настроек брендирования; при пустых полях — аккуратный fallback без ломки текущей вёрстки.
- [x] [plan4.8] Проверить превью-экраны `banquet_estimate_preview_screen.dart`, `purchase_list_screen.dart`, `kitchen_task_preview_screen.dart`, `prep_list_screen.dart` на передачу настроек/обновление.
- Разрешённые файлы: `lib/utils/banquet_estimate_pdf.dart`, `lib/utils/banquet_estimate.dart`, `lib/utils/purchase_pdf.dart`, `lib/utils/kitchen_task_pdf.dart`, `lib/utils/kitchen_task.dart`, `lib/utils/prep_list_export.dart`, `lib/screens/banquet_estimate_preview_screen.dart`, `lib/screens/purchase_list_screen.dart`, `lib/screens/kitchen_task_preview_screen.dart`, `lib/screens/prep_list_screen.dart`.
- Проверка: `flutter analyze --no-pub lib/utils/banquet_estimate_pdf.dart`, `flutter analyze --no-pub lib/utils/purchase_pdf.dart`, `flutter analyze --no-pub lib/utils/kitchen_task_pdf.dart`.
- Зависимости: требует `4.3`; `purchase_list_screen.dart` после `4.2` — последовательно.

### Ветвь 4.5 — Команда и роли (подэтап 4.5a)

- [x] [plan4.9] Модели/сервис ролей: `TeamMember` (`lib/models/team_member.dart`), роли `owner/admin/manager/cook/viewer`, `lib/services/role_service.dart` с проверкой прав (редактирование цен/заказов/склада/настроек). Локальное хранение участников и текущей роли.
- [x] [plan4.10] Экран `lib/screens/team_screen.dart`: список участников, назначение/смена роли, приглашение (заглушка/локальная запись до серверной части), предупреждение об ограничениях прав; вход из настроек.
- Разрешённые файлы: `lib/models/team_member.dart` (новый), `lib/services/role_service.dart` (новый), `lib/screens/team_screen.dart` (новый), `lib/screens/settings_screen.dart`.
- Проверка: `flutter analyze --no-pub lib/services/role_service.dart`, `flutter analyze --no-pub lib/screens/team_screen.dart`.
- Зависимости: требует `2.1`/`4.3` (настройки); от `4.9`–`4.10` зависят `4.6`, `4.7`.

### Ветвь 4.6 — Журнал действий (подэтап 4.5b)

- [x] [plan4.11] Модель `AuditLogEntry` и сервис `lib/services/audit_log_service.dart`: писать критические действия (изменение цены/продукта, слияние дублей, удаление заказа, списание/движение склада, смена роли) с актором, датой и кратким описанием; хранить в Hive с tombstone/лимитом без роста payload.
- [x] [plan4.12] Просмотр журнала в `team_screen.dart` (фильтр по типу/дате), подключение вызовов логирования в точках сохранения/удаления.
- Разрешённые файлы: `lib/models/audit_log_entry.dart` (новый), `lib/services/audit_log_service.dart` (новый), `lib/data/database_service.dart`, `lib/screens/team_screen.dart`, новые/изменяемые точки вызова перечислить при выполнении (не выходить за `lib/data/`, `lib/services/`, `lib/screens/team_screen.dart`).
- Проверка: `flutter analyze --no-pub lib/services/audit_log_service.dart`, `flutter analyze --no-pub lib/screens/team_screen.dart`.
- Зависимости: требует `4.5`; выполнять после `1.3`, `3.2`, `4.1`, `4.5`.

### Ветвь 4.7 — Синхронизация команды, устройства и тесты (подэтап 4.5c)

- [x] [plan4.13] Связать роли/участников с `auth_service.dart` и `sync_service.dart`: синхронизация состава/ролей с tombstone и батчингом под лимит ~2 МБ; учесть лимит устройств/сессий и смену роли при активной сессии (онлайн-проверка прав для чувствительных операций). *С учётом `.ai/DECISIONS.md` роли/аудит остаются локальными: реализована проверка активной сессии/прав без синхронизации состава; серверная часть — отдельная задача.*
- [x] [plan4.14] Тесты `test/role_service_test.dart`: матрица прав по ролям, запрет опасных операций для viewer/cook, смена роли, tombstone/синхронизация; проверить обратную совместимость без серверных полей.
- Разрешённые файлы: `lib/services/auth_service.dart`, `lib/services/sync_service.dart`, `lib/services/role_service.dart`, `lib/models/team_member.dart`, `lib/data/database_service.dart`, `test/role_service_test.dart` (новый).
- Проверка: `flutter analyze --no-pub lib/services/role_service.dart`, `flutter analyze --no-pub test/role_service_test.dart`.
- Зависимости: требует `4.5`, `4.6`; серверная часть ролей/лимита устройств при необходимости оформляется отдельной задачей после согласования.

## Сборка / Интеграция

- [ ] [I1] Проверить стыковку всех веток: `1.1–1.3 → 1.2/3.2`, `1.4 → 1.5/1.6/2.5`, `1.6 → 1.7`, `1.9 → 2.1 → 2.2/2.3`, `3.1–3.4 → 3.5`, `4.1 → 4.2`, `4.3 → 4.4`, `4.5 → 4.6 → 4.7`; выполнить code-review.
- [ ] [I2] Запустить `flutter analyze --no-pub` по всем изменённым файлам и исправить ошибки интеграции; проверить, что существующие тесты (включая `test/product_name_match_test.dart`) не сломаны.
- [ ] [I3] Отметить выполненные пункты как выполненные и после подтверждения пользователя перевести план в завершённый статус.
