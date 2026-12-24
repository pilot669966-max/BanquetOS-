# PLAN: Аудит BanquetOS — исправления логических дыр и оптимизации

STATUS: COMPLETED

> Предыдущий план (сохранность данных, бэкапы, JSON-экспорт, удаление аккаунта — Ветви А–Е) закрыт со статусом `COMPLETED` и заменён этим планом.
> Распределение: 1 файл на ветку, до 3 правок в ветке. Файлы в разных ветках не пересекаются; связи между ветками указаны в «Зависимостях».

## Ветвь-план 1 — `lib/utils/recipe_resolver.dart`

- [x] [plan1.1] В `resolveRecipeIngredients` считать коэффициент закладки П/Ф от `outputWeightGrams` (ручной `yieldGrams` или расчётный `finalOutputWeight`), а не от `finalOutputWeight` напрямую; тем самым привести себестоимость/КБЖУ/закупку/задания кухни к весу, который показывает UI рецепта (`recipe_resolver.dart:20-60`, `recipe.dart:256-267`).
- Разрешённые файлы: `lib/utils/recipe_resolver.dart`
- Проверка: `flutter analyze --no-pub lib/utils/recipe_resolver.dart`
- Зависимости: от него зависят `plan2`.

## Ветвь-план 2 — `lib/screens/recipe_edit_screen.dart`

- [x] [plan2.1] Убрать ручной расчёт КБЖУ/себестоимости полуфабрикатов и вызывать единый `resolveRecipeIngredients` (`recipe_edit_screen.dart:300-316`).
- [x] [plan2.2] Добавить защиту от циклов и превышения глубины в UI-расчёте (или полностью перевести его на resolver с guard).
- Разрешённые файлы: `lib/screens/recipe_edit_screen.dart`
- Проверка: `flutter analyze --no-pub lib/screens/recipe_edit_screen.dart`
- Зависимости: требует `plan1`.

## Ветвь-план 3 — `lib/data/database_service.dart`

- [x] [plan3.1] При удалении рецепта очищать/помечать tombstone ссылки на него в зависимых рецептах и заказах (либо блокировать удаление при наличии ссылок), чтобы не было тихого недоучёта в расчётах.
- [x] [plan3.2] Убрать `_cleanupOldTombstones()` из `init()` либо выполнять очистку только после подтверждённой синхронизации (`database_service.dart:85-105,575-600`).
- [x] [plan3.3] Согласовать purge-markers с импортом бэкапа: маркеры не должны блокировать восстановление удалённых записей из JSON-копии.
- Разрешённые файлы: `lib/data/database_service.dart`
- Проверка: `flutter analyze --no-pub lib/data/database_service.dart`
- Зависимости: согласовать с `plan8` (импорт бэкапа) и `plan14` (синхронизация).

## Ветвь-план 4 — `lib/services/auth_service.dart` (триал, удаление, сессия)

- [x] [plan4.1] Привязать триал и anti-clock к серверному времени/устройству: хранить server-issued timestamp, периодически перепроверять статус (timer/lifecycle), не доверять только локальным часам (`auth_service.dart:111-118,216-292,1104-1147`).
- [x] [plan4.2] Централизованный атомарный локальный wipe при `deleteAccount`: БД, entitlement-кеш, чувствительные ключи + persist-флаг повтора очистки (`auth_service.dart:664-817`).
- [x] [plan4.3] Единая политика сессии без refresh token или с `expiresAt == null`: не считать её бессрочно валидной офлайн, требовать онлайн-подтверждение/очищать (`auth_service.dart:548-603,949-960`).
- Разрешённые файлы: `lib/services/auth_service.dart`
- Проверка: `flutter analyze --no-pub lib/services/auth_service.dart`
- Зависимости: опирается на `plan15` (очистка ключей) и `plan26` (UI-делегирование); вместе с `plan5`.

## Ветвь-план 5 — `lib/services/auth_service.dart` (logout, гонки)

- [x] [plan5.1] `signOut`/logout: очищать локальные чувствительные/сервисные ключи (`kitchen_code`, `sync_worker_url`, `supabase_*`) через `KeysService` (`auth_service.dart:640-662`).
- [x] [plan5.2] In-flight guard для `login`/`replace-device` на уровне сервиса (`auth_service.dart:340-420`).
- Разрешённые файлы: `lib/services/auth_service.dart`
- Проверка: `flutter analyze --no-pub lib/services/auth_service.dart`
- Зависимости: требует `plan15`; тот же файл, что `plan4` — запускать последовательно/на интеграции.

## Ветвь-план 6 — `lib/services/entitlement_service.dart` (кеш, гонки)

- [x] [plan6.1] Проверять целостность/подпись entitlement-кеша (MAC или серверная подпись), не принимать неподписанный JSON (`entitlement_service.dart:77-104,335-371`).
- [x] [plan6.2] Отклонять кеш без `user_id` и при `currentUserId == null` (`entitlement_service.dart:507-521`).
- [x] [plan6.3] Single-flight/epoch для `refresh()` и `activate()`, игнорировать устаревшие ответы по эпохе (`entitlement_service.dart:108-288`).
- Разрешённые файлы: `lib/services/entitlement_service.dart`
- Проверка: `flutter analyze --no-pub lib/services/entitlement_service.dart`

## Ветвь-план 7 — `lib/services/entitlement_service.dart` (fallback, reset)

- [x] [plan7.1] При 401 и сетевой ошибке refresh не уходить молча в офлайн-fallback как `active`; требовать re-auth/пометить истёкшим (`entitlement_service.dart:373-427`).
- [x] [plan7.2] Сделать `reset()` await-аемым/сериализованным и убрать двойные неawait вызовы (`entitlement_service.dart:290-325`).
- Разрешённые файлы: `lib/services/entitlement_service.dart`
- Проверка: `flutter analyze --no-pub lib/services/entitlement_service.dart`
- Зависимости: тот же файл, что `plan6` — последовательно; `plan7.2` связано с `plan25`.

## Ветвь-план 8 — `lib/widgets/backup_export_controls.dart`

- [x] [plan8.1] Валидировать `_meta.app`, `formatVersion` и схему перед импортом; отклонять чужие/несовместимые бэкапы (`backup_export_controls.dart:107-174`).
- [x] [plan8.2] Не применять служебные `settings/lastSyncAt` из импортируемого бэкапа.
- Разрешённые файлы: `lib/widgets/backup_export_controls.dart`
- Проверка: `flutter analyze --no-pub lib/widgets/backup_export_controls.dart`
- Зависимости: связано с `plan3` (purge-markers/merge).

## Ветвь-план 9 — `lib/services/gemini_service.dart`

- [x] [plan9.1] Включить контролируемые ретраи AI POST (`retryable: true` / обёртка) и унифицировать обработку `TimeoutException/SocketException` в `_authorizedSend` (`gemini_service.dart:140-170,816-861`).
- [x] [plan9.2] Учитывать HTTP 408 как transient; `_kbjuRetryReason` должен принимать ответ воркера в формате `{text}` (`gemini_service.dart:761-808,947-951`).
- [x] [plan9.3] Добавить `responseSchema` (Structured Outputs) для основных запросов и расширить/логировать fallback-модели (`gemini_service.dart:96-97,214-239,812-827`).
- Разрешённые файлы: `lib/services/gemini_service.dart`
- Проверка: `flutter analyze --no-pub lib/services/gemini_service.dart`
- Зависимости: связано с `plan18` (408 в `HttpRetry`).

## Ветвь-план 10 — `lib/screens/scanner/receipt_scan_screen.dart`

- [x] [plan10.1] Одиночный скан проводить через `scanFileWithRetry` для паритета с пакетным (`receipt_scan_screen.dart:42-58,173-201`).
- [x] [plan10.2] Guard от повторного запуска до открытия пикера (`receipt_scan_screen.dart:42-52`).
- Разрешённые файлы: `lib/screens/scanner/receipt_scan_screen.dart`
- Проверка: `flutter analyze --no-pub lib/screens/scanner/receipt_scan_screen.dart`

## Ветвь-план 11 — `lib/screens/scanner/recipe_scan_screen.dart`

- [x] [plan11.1] Пакетное сохранение рецептов: предпросмотр/дедупликация по содержимому перед записью, защита от дублей при повторе (`recipe_scan_screen.dart:195-246,438-509`).
- [x] [plan11.2] Guard от повторного запуска до открытия пикера (`recipe_scan_screen.dart:60-79`).
- Разрешённые файлы: `lib/screens/scanner/recipe_scan_screen.dart`
- Проверка: `flutter analyze --no-pub lib/screens/scanner/recipe_scan_screen.dart`

## Ветвь-план 12 — `lib/screens/import/file_import_screen.dart`

- [x] [plan12.1] Проверять размер файла до `readAsBytes()` и ввести лимит для локального парсинга (`file_import_screen.dart:44-90`).
- [x] [plan12.2] Guard от повторного запуска во время выбора/чтения файла (`file_import_screen.dart:44-52`).
- [x] [plan12.3] Уточнить эвристику выбора колонки цены (заголовки/семантика вместо «первой числовой колонки») (`file_import_screen.dart:248-255`).
- Разрешённые файлы: `lib/screens/import/file_import_screen.dart`
- Проверка: `flutter analyze --no-pub lib/screens/import/file_import_screen.dart`

## Ветвь-план 13 — `lib/screens/orders/order_import_screen.dart`

- [x] [plan13.1] Лимит размера файла до `readAsBytes()` (`order_import_screen.dart:114-139`).
- [x] [plan13.2] Усечение/нормализация таблицы (строки/символы) перед `parseOrderText` (`order_import_screen.dart:159-163`).
- [x] [plan13.3] Guard от повторного запуска (`order_import_screen.dart:114-129`).
- Разрешённые файлы: `lib/screens/orders/order_import_screen.dart`
- Проверка: `flutter analyze --no-pub lib/screens/orders/order_import_screen.dart`

## Ветвь-план 14 — `lib/services/sync_service.dart`

- [x] [plan14.1] B9: при пустом облаке и существующем курсоре выполнять первичную полную выгрузку локальных данных (`sync_service.dart:345-466`).
- [x] [plan14.2] Сделать legacy-путь read→merge→upsert атомарным/восстановимым (порядок курсора, откат при сбое) (`sync_service.dart:288-345`).
- Разрешённые файлы: `lib/services/sync_service.dart`
- Проверка: `flutter analyze --no-pub lib/services/sync_service.dart`
- Зависимости: связано с `plan3`.

## Ветвь-план 15 — `lib/services/keys_service.dart`

- [x] [plan15.1] Централизованный метод очистки чувствительных/сервисных ключей при logout/delete (`keys_service.dart:15-35,131-135`).
- [x] [plan15.2] Валидация/нормализация `workerBaseUrl` и sync URL (`keys_service.dart:83-141`).
- Разрешённые файлы: `lib/services/keys_service.dart`
- Проверка: `flutter analyze --no-pub lib/services/keys_service.dart`
- Зависимости: используется в `plan4`/`plan5`.

## Ветвь-план 16 — `lib/widgets/scan_items_preview.dart`

- [x] [plan16.1] Дедупликация добавляемых позиций при batch-append (`scan_items_preview.dart:260-274`).
- [x] [plan16.2] Корректно обрабатывать бесплатную позицию/цену 0 (не блокировать осознанный импорт; безопасно пропускать цену) (`scan_items_preview.dart:298-333,675-747`).
- [x] [plan16.3] Схлопывать или предупреждать о существующих дублях в базе при сохранении (`scan_items_preview.dart:61-169`).
- Разрешённые файлы: `lib/widgets/scan_items_preview.dart`
- Проверка: `flutter analyze --no-pub lib/widgets/scan_items_preview.dart`

## Ветвь-план 17 — `lib/models/scan_results.dart`

- [x] [plan17.1] Валидировать отрицательные и аномально большие `quantity`, `totalWeightGrams`, `pricePerUnit` и числа КБЖУ; не подменять молча некорректные значения на 1 (`scan_results.dart:5-12,113-160`).
- Разрешённые файлы: `lib/models/scan_results.dart`
- Проверка: `flutter analyze --no-pub lib/models/scan_results.dart`

## Ветвь-план 18 — `lib/services/http_retry.dart`

- [x] [plan18.1] Добавить HTTP 408 в retryable-статусы/классификацию transient (`http_retry.dart:22`).
- Разрешённые файлы: `lib/services/http_retry.dart`
- Проверка: `flutter analyze --no-pub lib/services/http_retry.dart`
- Зависимости: связано с `plan9`.

## Ветвь-план 19 — `lib/services/ingredient_mapper.dart`

- [x] [plan19.1] Сохранять fuzzy-кандидатов базы при `needsClarification`, не отбрасывать их из-за точного поиска по канону (`ingredient_mapper.dart:51-133`).
- Разрешённые файлы: `lib/services/ingredient_mapper.dart`
- Проверка: `flutter analyze --no-pub lib/services/ingredient_mapper.dart`

## Ветвь-план 20 — `lib/utils/order_table_reader.dart`

- [x] [plan20.1] Поддержать выбор/объединение нескольких непустых листов XLSX либо явно предупреждать, что прочитан только первый (`order_table_reader.dart:66-79`).
- [x] [plan20.2] Лимиты на байты/колонки/длину ячеек до и во время парсинга (`order_table_reader.dart:66-155`).
- Разрешённые файлы: `lib/utils/order_table_reader.dart`
- Проверка: `flutter analyze --no-pub lib/utils/order_table_reader.dart`

## Ветвь-план 21 — `lib/screens/paywall_screen.dart`

- [x] [plan21.1] Добавить кнопку «Проверить снова» → `entitlementService.refresh()` и показ причины ошибки (`paywall_screen.dart:58-127,194-236`).
- Разрешённые файлы: `lib/screens/paywall_screen.dart`
- Проверка: `flutter analyze --no-pub lib/screens/paywall_screen.dart`

## Ветвь-план 22 — `lib/utils/image_pick.dart`

- [x] [plan22.1] Определять MIME по содержимому, а не по расширению, и синхронизировать с `GeminiService` (`image_pick.dart:55-106`, `gemini_service.dart:730-744`).
- [x] [plan22.2] Лимит суммарного размера/памяти при мультивыборе (`image_pick.dart:55-106`).
- Разрешённые файлы: `lib/utils/image_pick.dart`
- Проверка: `flutter analyze --no-pub lib/utils/image_pick.dart`
- Зависимости: согласовать с `plan9`.

## Ветвь-план 23 — `lib/utils/text_encoding.dart`

- [x] [plan23.1] Сигнализировать/логировать ошибку кодировки вместо тихого fallback на CP1251 (`text_encoding.dart:6-16`).
- Разрешённые файлы: `lib/utils/text_encoding.dart`
- Проверка: `flutter analyze --no-pub lib/utils/text_encoding.dart`

## Ветвь-план 24 — `lib/utils/dish_recipe_matcher.dart`

- [x] [plan24.1] Улучшить сопоставление рецепта (вес/категория/порог, нормализация коротких слов), чтобы снизить ложные привязки (`dish_recipe_matcher.dart:49-65`).
- Разрешённые файлы: `lib/utils/dish_recipe_matcher.dart`
- Проверка: `flutter analyze --no-pub lib/utils/dish_recipe_matcher.dart`

## Ветвь-план 25 — `lib/screens/auth_gate.dart`

- [x] [plan25.1] Entitlement-gate включён по умолчанию; отключение только явным флагом для тестов (`auth_gate.dart:60-69,189-209`).
- [x] [plan25.2] `await` сброса entitlement при logout/смене пользователя (`auth_gate.dart:140-147`).
- Разрешённые файлы: `lib/screens/auth_gate.dart`
- Проверка: `flutter analyze --no-pub lib/screens/auth_gate.dart`
- Зависимости: связано с `plan7`.

## Ветвь-план 26 — `lib/widgets/auth_status_card.dart`

- [x] [plan26.1] Делегировать локальный wipe сервису/оркестратору (не полагаться на UI после закрытия диалога), корректно показывать частичную ошибку/повтор (`auth_status_card.dart:62-94`).
- Разрешённые файлы: `lib/widgets/auth_status_card.dart`
- Проверка: `flutter analyze --no-pub lib/widgets/auth_status_card.dart`
- Зависимости: требует `plan4`/`plan15`.

## Сборка / Интеграция

- [x] [I1] Проверить стыковку зависимых веток (`plan1→plan2`, `plan3↔8/14`, `plan4→5/15/26`, `plan7→25`, `plan9↔18`), выполнить code-review.
- [x] [I2] `flutter analyze --no-pub` по всем изменённым файлам; исправить ошибки интеграции.
- [x] [I3] Отметить выполненные пункты `- [x]` и выставить `STATUS: COMPLETED` после подтверждения пользователя.
