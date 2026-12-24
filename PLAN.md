# PLAN: Сохранность данных, бэкапы, экспорт JSON и удаление аккаунта

STATUS: COMPLETED

> Предыдущий план (PDF в импорте заказа, тема, задники, логотип, пакетная загрузка фото — `PLAN_01`…`PLAN_05`) закрыт со статусом `COMPLETED` и остаётся архивом. Этот файл заменяет старый `PLAN.md` и задаёт новый план.

## Цель

Сделать так, чтобы пользователь не терял данные при удалении приложения или смене устройства, а серверные данные и аккаунт можно было безопасно резервировать и удалять:

1. Подсказки/онбординг: зачем привязывать аккаунт и включать автосинхронизацию.
2. Документированные серверные резервные копии таблицы `chef_sync_data` (Supabase backups / dump).
3. Понятный и подписанный экспорт JSON (имя файла, метаданные, куда сохраняется копия).
4. Полноценный сценарий удаления аккаунта: Worker endpoint + UI с подтверждением + очистка облачных и локальных данных + документация для поддержки/Data Safety.

## Текущее состояние и скрытые допущения

- **Аккаунт и синхронизация:** `lib/widgets/auth_status_card.dart` показывает статус входа/выхода, `lib/screens/sync_section.dart` — тумблер автосинхронизации, ручные «В облако»/«Из облака» и экспорт/импорт JSON. `AppSettings.syncEnabled` по умолчанию `false` и является локальной настройкой устройства (в облако не пишется, `app_settings.dart`). Подсказок «зачем включать синхронизацию» и «что данные локальные» сейчас нет.
- **Экспорт JSON:** `_exportJson` в `sync_section.dart` пишет `banquetos_backup_yyyy-MM-dd_HHmm.json` во временную папку (`getTemporaryDirectory`) и открывает системное окно «Поделиться» (`SharePlus`). Нет секунд в имени, метаданных внутри файла и явного объяснения пользователю, что временный файл нужно сохранить через окно «Поделиться». `DatabaseService.mergeAll` читает только известные ключи (`products`, `recipes`, `orders`, `menu_templates`, `ingredient_aliases`, `settings`), поэтому дополнительный блок метаданных безопасен для импорта.
- **Серверные бэкапы:** в `docs/PRODUCTION_CONFIG.md` и `docs/SUPABASE_SYNC_SETUP.md` нет отдельного чек-листа по бэкапам `chef_sync_data`. В `cloudflare-worker/wrangler.toml` есть KV `LICENSES_KV` (`trial_used:*`, `aicache:*`, `replace_device:*`), который не входит в бэкапы Supabase.
- **Удаление аккаунта:** в UI кнопки нет; Worker (`cloudflare-worker/src/index.js`) не имеет endpoint удаления; `docs/store-data-safety.md` обещает удаление через поддержку `pilot669966@gmail.com`. По SQL-файлам в `docs/`:
  - `chef_sync_data.user_id` → `auth.users(id) on delete cascade`;
  - `user_devices.user_id` → `auth.users(id) on delete cascade`;
  - `user_entitlements.user_id` → `auth.users(id) on delete cascade`;
  - `license_keys.bound_user_id` → `auth.users(id) on delete set null`.
- **Скрытые допущения/ограничения:**
  - Сторонних стейт-менеджеров нет: только `StatefulWidget` / `ValueNotifier` / `ChangeNotifier` (`AuthService.statusNotifier`, `DatabaseService extends ChangeNotifier`).
  - Новые зависимости в `pubspec.yaml` не добавляем; `service_role`-ключ остаётся только в Cloudflare Worker.
  - Worker-тесты запускаются встроенным Node: `cd cloudflare-worker; node --test test/*.test.js` (см. `docs/SUPABASE_ENTITLEMENT_SETUP.md`).
  - `AuthService.signOut()` уже делает best-effort `/auth/logout`, очищает ключи сессии, но сохраняет `auth_device_id`, `auth_trial_started_at`, `auth_last_seen_at` (анти-чит/триал). Это же поведение нужно сохранить при удалении аккаунта.
  - `SyncService` слушает `AuthService.statusNotifier` и отменяет таймер автосинхронизации при выходе/смене пользователя. При удалении аккаунта порядок действий: сначала сброс сессии (статус → `unauthenticated`), затем очистка локальной Hive-базы.
  - `DatabaseService` пока не имеет метода полной очистки локальных данных — его нужно добавить.
  - UI-стиль по `AGENTS.md`: скругления 12–16 px, отступы кратны 8 px, файлы больше 300 строк дробить; `sync_section.dart` уже 336 строк, новые блоки экспорта лучше выносить в отдельный виджет.

## Ветвь А — Онбординг и подсказки «Привяжите аккаунт и включите синхронизацию»

- [x] [A1] Создать `lib/widgets/sync_onboarding_card.dart`: компактная карточка-подсказка для экрана «Настройки», слушает `AuthService.statusNotifier`, `DatabaseService.instance` и `SyncService.instance`. Состояния:
  - не вошёл в аккаунт → «Данные хранятся только на этом устройстве. Войдите или зарегистрируйтесь, чтобы не потерять их при удалении приложения или смене телефона» + кнопка «Войти» (открывает `AuthScreen`, при возможности с вкладкой регистрации);
  - вошёл, но `syncEnabled == false` → «Включите автосинхронизацию, чтобы копия сохранялась в облаке» + кнопка «Включить синхронизацию» (ставит `syncEnabled = true` через `saveSettings(touch: false)` и запускает `SyncService.instance.syncNow(silent: true)`, как в `SyncSection`; при отсутствии конфигурации Supabase показывает понятное сообщение, а не молчание);
  - вошёл и `syncEnabled == true` → карточка скрыта (или краткая строка «Данные сохраняются в облаке»), чтобы не перегружать экран.
  - Не блокирует приложение, не требует нового поля в `AppSettings` и не показывает модальные окна при старте.
- [x] [A2] В `lib/screens/settings_screen.dart` вставить `SyncOnboardingCard` сразу после `AuthStatusCard` (одна строка, без роста логики файла).
- [x] [A3] В `lib/screens/auth/auth_screen.dart` добавить короткое пояснение на экране входа/регистрации: аккаунт нужен для резервной копии в облаке и переноса данных на новое устройство (без изменения существующих полей и флоу).
- [x] [A4] Добавить `test/sync_onboarding_card_test.dart`: состояния «не вошёл / вошёл без синхронизации / вошёл с синхронизацией», нажатие «Войти» открывает `AuthScreen`, нажатие «Включить» меняет `syncEnabled` и вызывает синхронизацию (фейковый `SyncService`/HTTP), вёрстка без overflow на 320x568.
- Разрешённые файлы:
  - `lib/widgets/sync_onboarding_card.dart` (новый)
  - `lib/screens/settings_screen.dart`
  - `lib/screens/auth/auth_screen.dart`
  - `test/sync_onboarding_card_test.dart` (новый)
- Проверка: `flutter analyze --no-pub lib/widgets/sync_onboarding_card.dart lib/screens/settings_screen.dart lib/screens/auth/auth_screen.dart test/sync_onboarding_card_test.dart`; `flutter test` — только по явной просьбе пользователя.
- Риски/границы: не менять `SyncSection` (файл занят Ветвью Б), не добавлять новые пакеты и не ломать существующие тесты `AuthScreen` (при необходимости поправить тексты только в своих файлах; если ломается `test/auth_gate_test.dart` — сообщить на интеграции).

## Ветвь Б — Понятный и подписанный экспорт JSON

- [x] [B1] Создать `lib/services/backup_export_service.dart` с чистыми функциями:
  - `buildBackupFileName(DateTime now)` → `banquetos_backup_YYYY-MM-DD_HHmmss.json` (секунды, локальное время устройства);
  - `buildBackupPayload(Map<String, dynamic> data, {DateTime? now})` → копия `data` + верхнеуровневый блок `_meta`: `app: 'BanquetOS'`, `formatVersion: 1`, `exportedAt` (UTC ISO-8601), `counts` по коллекциям (`products`, `recipes`, `orders`, `menu_templates`, `ingredient_aliases`), `includesLocalOnly: false`. Данные не мутировать.
- [x] [B2] В `lib/screens/sync_section.dart`:
  - использовать сервис из B1 для имени файла и содержимого;
  - перед экспортом показывать короткий диалог/пояснение: как будет называться файл, что после нажатия откроется системное окно «Поделиться», где нужно выбрать «Сохранить в файлы» / «Диск» / отправить себе, и что временная копия в кеше приложения сама не сохраняется навсегда;
  - в `ShareParams` передавать осмысленные `subject` и `text` с именем файла и датой; учитывать результат `SharePlus` (показать snackbar с именем файла или «Экспорт отменён»);
  - обрабатывать ошибки и не оставлять «зависший» индикатор;
  - при необходимости вынести блок экспорта/импорта в `lib/widgets/backup_export_controls.dart`, чтобы `sync_section.dart` не разрастался (лимит 300 строк по `AGENTS.md`).
- [x] [B3] Импорт `_importJson`: не ломать существующий формат; при наличии `_meta.exportedAt` показывать дату копии в диалоге подтверждения (необязательно, если не усложняет код).
- [x] [B4] Тесты: `test/backup_export_service_test.dart` (имя файла, метаданные, отсутствие мутации, `mergeAll` игнорирует `_meta`), обновить `test/sync_section_test.dart` под новые тексты/диалог экспорта.
- Разрешённые файлы:
  - `lib/screens/sync_section.dart`
  - `lib/services/backup_export_service.dart` (новый)
  - `lib/widgets/backup_export_controls.dart` (новый, только если нужен для декомпозиции)
  - `test/backup_export_service_test.dart` (новый)
  - `test/sync_section_test.dart`
- Проверка: `flutter analyze --no-pub lib/screens/sync_section.dart lib/services/backup_export_service.dart lib/widgets/backup_export_controls.dart test/backup_export_service_test.dart test/sync_section_test.dart` (анализировать только реально изменённые файлы); `flutter test` — только по явной просьбе.
- Риски/границы: не менять схему экспорта, которую читает `mergeAll`; не использовать `getApplicationDocumentsDirectory` как «видимое пользователю» место без проверки; не добавлять пакеты; не трогать `lib/services/auth_service.dart` и `auth_status_card.dart` (другие ветви).

## Ветвь В — Документация серверных резервных копий (`chef_sync_data`)

- [x] [V1] Создать `docs/BACKUP_SETUP.md`:
  - что бэкапим: `public.chef_sync_data`, таблицы `public.user_devices`, `public.user_entitlements`, `public.license_keys`, пользователей `auth.users`; отметить, что Cloudflare KV (`trial_used:*`, `aicache:*`, `replace_device:*`) не бэкапится Supabase и перечислить последствия его потери;
  - варианты: встроенные бэкапы Supabase Dashboard (**Database → Backups**: daily/weekly, retention по тарифу), PITR на платном тарифе, ручной дамп через `pg_dump`/`supabase db dump` (команды-шаблоны без паролей/секретов, строка подключения берётся из Dashboard и не коммитится);
  - регулярность и хранение: минимум 1 автоматический бэкап в сутки + периодическая выгрузка второй копии вне провайдера; срок хранения согласован с `docs/store-data-safety.md` (удаление из бэкапов в течение обычного цикла);
  - проверка восстановления: раз в квартал (или перед релизом) восстановить дамп в отдельный тестовый проект/схему, проверить наличие строки `chef_sync_data` и RPC `chef_sync_merge`;
  - чек-лист администратора с чекбоксами, RPO/RTO-ориентиры, ответственный и место хранения паролей (менеджер секретов, не репозиторий).
- [x] [V2] В `docs/PRODUCTION_CONFIG.md` добавить пункт чек-листа «Резервное копирование Supabase настроено и проверено» со ссылкой на `docs/BACKUP_SETUP.md`.
- [x] [V3] В `docs/SUPABASE_SYNC_SETUP.md` добавить короткий раздел «Резервное копирование» со ссылкой на `docs/BACKUP_SETUP.md`.
- Разрешённые файлы:
  - `docs/BACKUP_SETUP.md` (новый)
  - `docs/PRODUCTION_CONFIG.md`
  - `docs/SUPABASE_SYNC_SETUP.md`
- Проверка: ручная вычитка Markdown и ссылок, отсутствие секретов/паролей/реальных ключей в примерах; никаких запусков дампов против production в рамках ветви.
- Риски/границы: не выдумывать новые зависимости и скрипты с внешними утилитами; не менять `docs/store-data-safety.md` (файл Ветви Е), не обещать конкретный тариф Supabase без проверки в Dashboard.

## Ветвь Г — Worker: безопасное удаление аккаунта (`SUPABASE_SERVICE_ROLE_KEY`)

Выделяется в отдельную ветвь, потому что операция необратима и требует аккуратной работы с `service_role`, admin API Supabase Auth и идемпотентности. Реализуем полноценно, с обязательными тестами; при невозможности проверить admin API на тестовом проекте — не выкатывать кнопку (см. риски).

- [x] [G1] Добавить в `cloudflare-worker/src/index.js` маршрут `POST /v1/account/delete` (после общей проверки JWT и per-user rate-limit, как остальные `/v1/*`; `userId` берётся только из проверенного JWT, не из тела):
  - метод только `POST`, иначе `405 Method not allowed`;
  - тело JSON: `{ "confirm": "DELETE", "password": "<текущий пароль>" }`; иначе `400 INVALID_REQUEST` (пустой/невалидный JSON, нет `confirm === 'DELETE'`, пустой `password`);
  - проверка пароля: `supabaseTokenGrant(env, 'password', { email, password }, cors)` с `email` из `validateSupabaseToken`; при ошибке — `401 INVALID_CREDENTIALS` (или согласованный код из существующих), полученную сессию сразу отозвать best-effort через `/auth/v1/logout`;
  - при отсутствии/некорректности `SUPABASE_SERVICE_ROLE_KEY` или `SUPABASE_URL` → `502 WORKER_MISCONFIGURED`;
  - очистка service-role запросами к REST Supabase (с `apikey` и `Authorization: Bearer <service_role>`):
    1. `PATCH /rest/v1/license_keys?bound_user_id=eq.<userId>` → `{ bound_user_id: null, bound_device_id: null }` (строки лицензий не удаляем — бухгалтерия/антифрод; ключ отвязывается);
    2. `DELETE /rest/v1/chef_sync_data?user_id=eq.<userId>`;
    3. `DELETE /rest/v1/user_devices?user_id=eq.<userId>`;
    4. `DELETE /rest/v1/user_entitlements?user_id=eq.<userId>`;
    - `404`/пустой результат при удалении допустим (идемпотентность); любая ошибка любого шага → `502` с кодом (`ACCOUNT_DELETE_FAILED`/существующим `ENTITLEMENT_STORE_MISSING` и т.п.), пользователь Supabase Auth **не** удаляется, чтобы повтор был безопасен;
  - удаление пользователя Supabase Auth: `DELETE ${SUPABASE_URL}/auth/v1/admin/users/${encodeURIComponent(userId)}` с service-role; `200`/`204` — успех; `404` — считать уже удалённым (идемпотентно); иная ошибка → `502`;
  - best-effort очистка KV при наличии `LICENSES_KV`: удалить `replace_device:<userId>`; **не** удалять `trial_used:<deviceId>` (не привязан к user id, анти-абуз, согласовано с `docs/store-data-safety.md`) и `aicache:*` (не привязан к пользователю, TTL 30 дней);
  - ответ `200 { "ok": true }`; при повторном вызове после успешного удаления общий JWT-фильтр вернёт `401` — это штатно, задокументировать в README (клиент считает такой повтор завершённым после локального выхода).
- [x] [G2] Создать `cloudflare-worker/test/account_delete.test.js` (моки `globalThis.fetch`, как в `auth.test.js`):
  - успешный сценарий: проверка пароля, отзыв сессии, порядок/URL/методы/заголовки `apikey`/`Authorization` service-role, `encodeURIComponent(userId)`, вызов admin DELETE, `KV.delete('replace_device:...')`, ответ `200`;
  - неверный пароль → `401 INVALID_CREDENTIALS`, нет service-role очистки и admin DELETE;
  - неверный `confirm`/пустой пароль/битый JSON → `400 INVALID_REQUEST`;
  - `GET /v1/account/delete` → `405`; без/с битым JWT → `401` (общий фильтр);
  - нет `SUPABASE_SERVICE_ROLE_KEY` → `502 WORKER_MISCONFIGURED` без удаления;
  - ошибка очистки (например, `500` на `DELETE chef_sync_data`) → `502`, admin DELETE не вызывается;
  - `404` на admin DELETE → `200` (идемпотентность);
  - отсутствие `LICENSES_KV` не ломает удаление аккаунта.
- [x] [G3] Обновить `cloudflare-worker/README.md`: раздел про `/v1/account/delete` (тело, коды ошибок, что удаляется/что сохраняется, требование `SUPABASE_SERVICE_ROLE_KEY`), отметить, что `DELETE /auth/v1/admin/users/{id}` требует service-role.
- Разрешённые файлы:
  - `cloudflare-worker/src/index.js`
  - `cloudflare-worker/test/account_delete.test.js` (новый)
  - `cloudflare-worker/README.md`
- Проверка: `cd cloudflare-worker; node --test test/*.test.js` (все тесты Worker, включая новые). Деплой `wrangler deploy` и реальные запросы к Supabase — только по явной команде пользователя и на тестовом пользователе.
- Риски/границы: не принимать `userId` из тела (только JWT); не делать endpoint без JWT; не удалять `license_keys`, `trial_used:*`, `aicache:*`; не логировать пароль/токены; не менять RLS и SQL-схему; если admin API Supabase ведёт себя иначе (другой путь/код) — остановиться, зафиксировать и запросить указания, не «обходя» проверку.

## Ветвь Д — Клиент: сценарий удаления аккаунта в приложении

Зависит от контракта Ветви Г (`POST /v1/account/delete`), но может разрабатываться параллельно по этому контракту.

- [x] [D1] В `lib/services/auth_service.dart` добавить `Future<DeleteAccountResult> deleteAccount({required String password})`:
  - требует активную сессию; перед запросом при необходимости обновить access-токен существующим механизмом;
  - `POST $_workerBase/v1/account/delete` с `Authorization: Bearer <accessToken>`, `Content-Type: application/json`, телом `{ "confirm": "DELETE", "password": password }`;
  - понятные сообщения об ошибках: неверный пароль (`401/403 INVALID_CREDENTIALS`), нет сети/таймаут, `502`/`5xx`, `401` истёкшей сессии; ошибки не очищают сессию и локальные данные;
  - при успехе (или `401` после подтверждённого удаления — только если сервер вернул структурированный ответ; иначе не считать успехом) очистить сессию так же, как `signOut()`, но **без** обязательного вызова `/auth/logout` (пользователь уже удалён; best-effort допустим), не трогая `auth_device_id`, `auth_trial_started_at`, `auth_last_seen_at`; сбросить `_subscription`, `_sessionToken`, `_userEmail`, `_refreshToken`, `_userId`, `_tokenExpiresAt`, `_offline`, `_rememberSession`, очистить ключи сессии, увеличить `_sessionEpoch`, `_emit()`;
  - защита от повторных вызовов (in-flight/epoch), как в существующих методах.
- [x] [D2] В `lib/data/database_service.dart` добавить `Future<void> clearAllData()`: очистить все локальные боксы (`products`, `recipes`, `orders`, `menu_templates`, `ingredient_aliases`, `settings`), сбросить кеши/состояние настроек к значениям по умолчанию и `notifyListeners()`; ошибки не должны оставлять приложение в полуочищенном состоянии без уведомления (вернуть/пробросить ошибку, чтобы UI мог сообщить). Настройка `syncEnabled` после сброса `false`.
- [x] [D3] UI удаления:
  - создать `lib/widgets/delete_account_dialog.dart`: предупреждение о необратимости, список что удаляется (аккаунт, облачные данные синхронизации, устройства, право доступа; локальные данные на этом устройстве), что произойдёт с лицензией (ключ отвязывается и не удаляется из бухгалтерских записей), поле пароля, требование ввести подтверждение `УДАЛИТЬ` (кнопка подтверждения активна только при совпадении пароля/фразы и не пустом пароле), индикатор выполнения, вывод ошибки сервера, стиль по `AGENTS.md`;
  - в `lib/widgets/auth_status_card.dart` в состоянии `authenticated` добавить аккуратную destructive-кнопку «Удалить аккаунт» (отдельно от «Выйти»), открывающую диалог; после успеха: дождаться сброса сессии, вызвать `DatabaseService.instance.clearAllData()`, показать snackbar «Аккаунт удалён. Локальные данные очищены»; если очистка Hive не удалась — сообщить, что облачный аккаунт удалён, а локальные данные нужно удалить вручную/повторить;
  - `AuthGate` сам отреагирует на `statusNotifier` (покажет `AuthScreen` или триальный `MainScreen`).
- [x] [D4] Тесты:
  - `test/auth_service_test.dart`: успешное удаление (запрос с токеном и телом, очистка ключей сессии, сохранение trial/device_id/last_seen, `isLoggedIn == false`), ошибки сервера/сети не очищают сессию, отсутствие сессии;
  - `test/delete_account_flow_test.dart` (новый): виджет-тесты диалога (кнопка disabled без пароля/фразы, успешный сценарий с фейковым `AuthService`, показ ошибки, вызов очистки БД);
  - `test/database_clear_test.dart` (новый): `clearAllData` очищает все коллекции и сбрасывает настройки;
  - при необходимости точечно обновить `test/auth_gate_test.dart` (только тесты `AuthStatusCard`, если новая кнопка/тексты влияют на существующие проверки).
- Разрешённые файлы:
  - `lib/services/auth_service.dart`
  - `lib/data/database_service.dart`
  - `lib/widgets/auth_status_card.dart`
  - `lib/widgets/delete_account_dialog.dart` (новый)
  - `test/auth_service_test.dart`
  - `test/delete_account_flow_test.dart` (новый)
  - `test/database_clear_test.dart` (новый)
  - `test/auth_gate_test.dart` (только при необходимости поправить существующие проверки `AuthStatusCard`)
- Проверка: `flutter analyze --no-pub lib/services/auth_service.dart lib/data/database_service.dart lib/widgets/auth_status_card.dart lib/widgets/delete_account_dialog.dart test/auth_service_test.dart test/delete_account_flow_test.dart test/database_clear_test.dart`; `flutter test` — только по явной просьбе пользователя.
- Риски/границы: не хранить пароль после запроса; не удалять `auth_device_id`/триал; не очищать локальные данные до успешного ответа сервера; не менять `sync_section.dart`/`sync_onboarding_card.dart` (другие ветви); не добавлять зависимости; не показывать кнопку удаления в неавторизованном состоянии.

## Ветвь Е — Документация удаления аккаунта и согласование с Data Safety / Privacy Policy

- [x] [E1] Создать `docs/ACCOUNT_DELETION.md`:
  - пользовательский путь: «Настройки → Аккаунт → Удалить аккаунт» (пароль + подтверждение `УДАЛИТЬ`), что удаляется/сохраняется, необратимость;
  - резервный путь через поддержку `pilot669966@gmail.com` / Telegram `@golovkojenia` (если пользователь не может войти или предпочитает запрос);
  - процедура для администратора: удаление пользователя в Supabase Dashboard (**Authentication → Users → Delete user**) или через `DELETE /auth/v1/admin/users/{id}` с service-role; проверка каскадного удаления `chef_sync_data`, `user_devices`, `user_entitlements`, отвязка `license_keys`; очистка KV `replace_device:<userId>`; срок до 30 дней; что остаётся (`trial_used`, обезличенные/бухгалтерские записи, бэкапы до истечения цикла);
  - шаблон ответа пользователю и чек-лист проверки после удаления.
- [x] [E2] Обновить `docs/store-data-safety.md`: в разделах 1 и 5 указать, что удаление доступно и в приложении (Настройки → Аккаунт → Удалить аккаунт), и через поддержку; уточнить, что `trial_used`/обезличенные идентификаторы и записи лицензий могут сохраняться для антифрода/учёта, а кеш AI в KV не привязан к аккаунту и истекает по TTL; ответы формы (удаление — Yes) не менять на «Нет».
- [x] [E3] Обновить `docs/privacy-policy.html` (публичная страница GitHub Pages): в разделе «Удаление аккаунта и данных» добавить путь в приложении и резервный путь через поддержку, не ломая вёрстку/якоря.
- [x] [E4] В `docs/SUPABASE_AUTH_SETUP.md` добавить короткий раздел об удалении аккаунта (кнопка в приложении, Worker `POST /v1/account/delete`, требование `SUPABASE_SERVICE_ROLE_KEY` в Worker, ручное удаление через Dashboard).
- Разрешённые файлы:
  - `docs/ACCOUNT_DELETION.md` (новый)
  - `docs/store-data-safety.md`
  - `docs/privacy-policy.html`
  - `docs/SUPABASE_AUTH_SETUP.md`
- Проверка: ручная вычитка, проверка HTML-структуры/ссылок, отсутствие секретов; согласовать формулировки с фактическим поведением Ветвей Г/Д.
- Риски/границы: не менять `docs/BACKUP_SETUP.md`, `docs/PRODUCTION_CONFIG.md`, `docs/SUPABASE_SYNC_SETUP.md` (Ветвь В); не публиковать страницы и не коммитить секреты.

## Сборка / Интеграция

- [x] [I1] Проверить стыковку веток: Ветвь Д соответствует контракту Ветви Г (путь, тело, коды ошибок), тексты Ветви А/Б не конфликтуют с существующими тестами, документация В/Е соответствует реализации; выполнить code-review всех веток.
- [x] [I2] Запустить `flutter analyze --no-pub` по всем изменённым Dart-файлам из веток А, Б, Д; запустить `cd cloudflare-worker; node --test test/*.test.js`; проверить ссылки в документации. `flutter build` и `flutter test` — только по явной просьбе пользователя.
- [x] [I3] Отметить выполненные пункты `- [x]` во всех ветвях и выставить `STATUS: COMPLETED` в первой строке этого файла после подтверждения пользователя.

## Что сознательно не делаем / общие риски

- Не добавляем новые пакеты в `pubspec.yaml` и не вводим сторонние стейт-менеджеры.
- Не храним `SUPABASE_SERVICE_ROLE_KEY` и пароли в клиенте/репозитории/логах; не делаем endpoint удаления без JWT и не принимаем `userId` из тела.
- Не удаляем `license_keys`, `trial_used:*` и `aicache:*` при удалении аккаунта (учёт/антифрод/TTL), это явно документируется.
- Не настраиваем автоматический cron-бэкап в репозитории и не запускаем `pg_dump`/восстановление против production в рамках плана — только документация и чек-лист администратора; тестовое восстановление выполняется вручную на отдельном проекте.
- Не запускаем `flutter build`/`flutter test` и не деплоим Worker без явной просьбы пользователя.
- Главный риск — необратимое удаление аккаунта и корректность admin API Supabase (`DELETE /auth/v1/admin/users/{id}`). Если нет возможности проверить endpoint на тестовом пользователе/проекте, Ветви Г и Д не выкатываются: остаются документация и поддержка (Ветвь Е), а кнопка в приложении откладывается до проверки. При любой ошибке очистки аккаунт Supabase Auth не удаляется, чтобы не оставить «полуудалённое» состояние.
