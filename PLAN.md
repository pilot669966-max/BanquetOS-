STATUS: COMPLETED
# План: серверный LWW-merge по `updatedAt` и усиление стабильности синка (B2)

> **Как работать с планом (правила из `AGENTS.md`):**
> - Без явной команды пользователя выполнять только один первый невыполненный пункт (`- [ ]`) либо указанную ветвь.
> - Правки вносить точечно через `edit`; новые зависимости в `pubspec.yaml` не добавлять.
> - После правок в `lib/` — запускать `flutter analyze --no-pub <изменённый файл>`; полная сборка/`flutter test` — только по явной команде.
> - Внутри параллельной ветви не редактировать `PLAN.md` и не трогать файлы чужих ветвей; ID выполненных пунктов перечислять в отчёте.
> - Общий файл `cloudflare-worker/src/index.js` между ветвями B и F (если запускаются вместе) — редактировать только последовательно.
> - Сначала раскатка сервера (SQL → Worker), затем клиент: см. «Этап E».

## Цель

Убрать окно гонки из синхронизации BanquetOS: перенести LWW-слияние с клиента на
сервер (Supabase), чтобы при одновременной записи двух устройств merge был атомарным
и ни одно изменение не терялось. Параллельно — усилить стабильность синка (курсор,
ошибки/таймауты/retry, идемпотентность, обратная совместимость, rollback).

### Текущее состояние (факт)

- `chef_sync_data` — одна строка на пользователя: `id`(=user_id) / `user_id uuid` /
  `payload jsonb` (все данные) / `updated_at timestamptz`; RLS `owner full access`.
- Клиент (`SyncService._upload`) делает read → client-side merge (`_mergePayloads`) →
  upsert полного payload. При одновременной записи двух устройств есть окно гонки
  (оба читают одно состояние и перезаписывают друг друга).
- Правила merge/LWW/tombstone/UTC/aliases/purge-маркеры уже реализованы и проверены в
  `DatabaseService` (`_shouldApplyRemote`, `_recordTimestamp`, `mergeAll`,
  `_pickNewerSettings`, `exportDelta`, `saveSyncCursor`). Их поведение — эталон, который
  серверный merge обязан воспроизвести 1:1.
- Cloudflare Worker (`banquetos`) умеет проверять Supabase JWT (`/auth/v1/user`),
  rate-limit, лимит тела, таймаут upstream и CORS; sync-эндпоинтов нет.

### Целевая архитектура

1. **SQL RPC** `public.chef_sync_merge(p_user_id uuid, p_delta jsonb)` (`SECURITY DEFINER`,
   `FOR UPDATE`) — атомарный построчный merge дельты в существующий `payload` по LWW;
   возвращает `{payload, cursor, applied}`. Выполняется только ролью `service_role`.
2. **Worker-эндпоинт** `POST/GET /v1/sync` — проверка JWT → `user_id`, rate-limit и
   лимит тела, вызов RPC с `SUPABASE_SERVICE_ROLE_KEY`, проброс ответа клиенту.
3. **Клиент** `SyncService` — вместо read→merge→upsert отправляет дельту на `/v1/sync`,
   применяет возвращённый `payload` через существующий `mergeAll`, сохраняет возвращённый
   `cursor`. При недоступности серверного merge — безопасный fallback на текущий путь.

---

## Карта веток и общих файлов

| Ветвь | Зона ответственности | Ключевые файлы |
|---|---|---|
| A | SQL: RPC атомарного LWW-merge + миграция + права | `docs/supabase_sync_merge.sql` (новый), `lib/services/sync_service.dart` (только текст `createTableSql`), `docs/SUPABASE_SYNC_SETUP.md` |
| B | Worker: sync-эндпоинт `/v1/sync`, service_role, контракт | `cloudflare-worker/src/index.js`, `cloudflare-worker/wrangler.toml`, `cloudflare-worker/README.md` |
| C | Клиент: переход на серверный merge + fallback + стабильность | `lib/services/sync_service.dart`, `lib/services/keys_service.dart`, `.env.example` |
| D | Тесты: Dart-клиент, Worker JS (при node), SQL тест-план | `test/sync_server_merge_test.dart` (новый), `test/sync_service_test.dart`, `cloudflare-worker/test/sync.test.js` (новый), `docs/supabase_sync_merge_test.sql` (новый) |
| E | Раскатка, ручная проверка двух устройств, обратная совместимость, rollback, docs | без правок кода (действия пользователя + проверки) |
| F | Интеграция: полный `flutter analyze`, код-ревью стыковки | весь проект (проверка) |

**Последовательные зависимости:**
- **A → B → C**: контракт RPC (A) определяет вызов Worker (B), который определяет
  клиентский запрос (C). Выполнять строго в этом порядке.
- **D** (тесты клиента) — после C; SQL/JS тесты — после A/B соответственно (могут идти
  вместе с ветвью по мере готовности, но фиксируются после).
- **E** — только после A, B, C (сервер и клиент готовы).
- **F** — после всех ветвей.
- Внутри ветви C все пункты последовательны (общие `sync_service.dart`, `keys_service.dart`).

---

## Ветвь A — SQL: RPC атомарного LWW-merge (сервер)

> Изменения БД вносит **пользователь** в Supabase SQL Editor (или через файл
> `docs/supabase_sync_merge.sql`). В этой ветви код `lib/` не меняется, кроме текста
> `SyncService.createTableSql` (опционально, для кнопки «SQL таблицы»).

### [x] A1. Функция `chef_sync_merge` — атомарный LWW-merge дельты (CRITICAL)

- **Приоритет:** CRITICAL (ядро B2)
- **Target files:**
  - `docs/supabase_sync_merge.sql` (новый — полный текст миграции + комментарии)
  - `lib/services/sync_service.dart` (опционально: расширить `createTableSql`, чтобы
    кнопка «SQL таблицы» предлагала актуальный SQL)
- **Контракт функции (спецификация):**
  - `public.chef_sync_merge(p_user_id uuid, p_delta jsonb) returns jsonb`
    `language plpgsql security definer stable? no — volatile` (меняет данные).
  - Вход `p_delta` — частичные коллекции (могут отсутствовать): `products`, `recipes`,
    `orders`, `menu_templates`, `ingredient_aliases` (массивы записей) и `settings`
    (объект). Каждая запись массива: `id` (text), `updatedAt` (ISO-8601 UTC),
    `deletedAt` (опц., tombstone). Это в точности формат `DatabaseService.exportDelta`.
  - Выход (jsonb): `{"payload": {...}, "cursor": "<ISO-UTC>", "applied": <int>}`.
- **Что сделать (поведение, 1:1 с `DatabaseService`):**
  1. Гарантировать строку: `insert ... on conflict (user_id) do nothing` пустой строкой,
     затем `select ... for update` по `user_id` — сериализует одновременные merge двух
     устройств в одной транзакции (это и закрывает окно гонки).
  2. Слить каждую коллекцию из `_listKeys` построчно по `id`:
     - метка записи = `greatest(updatedAt, deletedAt)` в UTC;
     - побеждает более новая метка; при равенстве — tombstone (`deletedAt` непустой)
       приоритетнее живой записи (точно как `_shouldApplyRemote`);
     - нет существующей записи → берём входящую; `id` отсутствует/пустой → пропускаем.
  3. `settings` — объект: побеждает более новый `updatedAt`; при равенстве/отсутствии
     метки — сохранить существующее (серверный аналог `_pickNewerSettings`, где «local» =
     существующий `payload`). Из результата всегда убирать `syncEnabled`
     (локальная настройка устройства — в облако не пишется). `syncedAt` — служебная
     метка, ставится сервером, не мержится по LWW.
  4. `ingredient_aliases` — та же LWW-логика по `id`, `productId`, `updatedAt`/`deletedAt`.
  5. Записать `payload` и `updated_at = now()` (серверное UTC), вернуть
     `cursor` = новое `updated_at` (или `now()` транзакции), `applied` = число применённых
     записей.
  - Важно: сервер **не хранит** и **не возвращает** `syncEnabled`; purge-маркеры и защита
    от воскрешения остаются клиентскими (применяются в `mergeAll` при применении ответа).
- **Критерий проверки:**
  - Одновременные `chef_sync_merge` двух «устройств» не теряют ни одну запись (FOR UPDATE).
  - LWW/tombstone/UTC воспроизводит решения `DatabaseService` на одинаковых входных данных.
  - `syncEnabled` отсутствует в итоговом `payload`.
  - Проверка в SQL Editor по `docs/supabase_sync_merge_test.sql` (см. D3) проходит.
- **Команды проверки:** вручную в Supabase SQL Editor выполнить файл миграции и тест-скрипт
  D3; для Dart-стороны — `flutter analyze --no-pub lib/services/sync_service.dart`.

### [x] A2. Права на функцию + документирование (CRITICAL/безопасность)

- **Приоритет:** CRITICAL
- **Target files:**
  - `docs/supabase_sync_merge.sql`
  - `docs/SUPABASE_SYNC_SETUP.md` (обновить раздел про таблицу/RPC)
- **Что сделать:**
  1. `revoke execute on function public.chef_sync_merge(uuid, jsonb) from public, anon, authenticated;`
     и `grant execute ... to service_role;` — вызывать RPC может только `service_role`
     (Worker), клиент напрямую вызывать не может. В функцию не доверять `p_user_id`
     «из сети»: она вызывается только Worker-ом с уже проверенным JWT-`user_id`.
  2. Зафиксировать, что `service_role` обходит RLS и используется **только** на сервере
     (Worker), в приложение не передаётся.
  3. Обновить `docs/SUPABASE_SYNC_SETUP.md`: новая схема «серверный merge», порядок
     выполнения SQL, что старые клиенты продолжают работать с тем же `payload`.
- **Критерий проверки:**
  - `pg_proc`/`information_schema.role_routine_grants` показывает `EXECUTE` только для
    `service_role` (и владельца), не для `public`/`anon`/`authenticated`.
  - Прямой вызов RPC от имени `authenticated` (без Worker) отклоняется.
  - Документация актуальна и совпадает с файлом миграции.
- **Команды проверки:** в SQL Editor
  `select ... from information_schema.role_routine_grants where routine_name='chef_sync_merge';`
  (ожидаем только `service_role`), плюс выборочный `select public.chef_sync_merge(...)`
  под `authenticated` → ошибка прав.

---

## Ветвь B — Worker: sync-эндпоинт `/v1/sync`

### [x] B1. Эндпоинт `POST /v1/sync` + вызов RPC через service_role (CRITICAL)

- **Приоритет:** CRITICAL
- **Target files:**
  - `cloudflare-worker/src/index.js`
  - `cloudflare-worker/wrangler.toml`
- **Контракт эндпоинта (спецификация):**
  - Маршруты: `POST /v1/sync` (merge) и `GET /v1/sync` (pull-only).
  - Аутентификация — существующая: `Authorization: Bearer <Supabase JWT>`, проверка через
    `GET ${SUPABASE_URL}/auth/v1/user`; `401` при отсутствии/невалидном токене.
  - Rate-limit — существующий per-user (отдельный/общий лимит на sync, см. B2); `429`.
  - Запрос `POST` (тело JSON):
    `{"delta": {коллекции... , "settings"?}, "cursor": "<ISO-UTC>"?}`.
  - Ответ `200`: `{"payload": {коллекции..., "settings", "syncedAt"}, "cursor": "<ISO-UTC>", "applied": <int>}`.
  - `GET /v1/sync` → `{"payload": ..., "cursor": "<ISO-UTC>"}` (без merge).
  - Вызов RPC: `POST ${SUPABASE_URL}/rest/v1/rpc/chef_sync_merge` с заголовками
    `apikey: <SUPABASE_SERVICE_ROLE_KEY>`, `Authorization: Bearer <SUPABASE_SERVICE_ROLE_KEY>`,
    тело `{"p_user_id": user.id, "p_delta": delta}`; ответ RPC пробрасывается клиенту.
- **Что сделать:** добавить ветку маршрутизации в `fetch` для `/v1/sync` (GET/POST),
  реализовать хелпер вызова RPC с service_role (переиспользуя `fetchWithTimeout`,
  `readLimitedBody`, `jsonResponse`/`errorResponse`). Проверять `env.SUPABASE_SERVICE_ROLE_KEY`.
- **Критерий проверки:** успешный `POST` с валидным JWT возвращает `payload/cursor/applied`;
  `GET` возвращает payload; `401` без токена; корректная маппинг ошибок RPC (см. B2).
- **Команды проверки:** `node --check cloudflare-worker/src/index.js`; smoke-тест через
  `wrangler dev` + curl (ручная проверка E2).

### [x] B2. Безопасность, лимиты, ошибки, идемпотентность (CRITICAL)

- **Приоритет:** CRITICAL
- **Target files:**
  - `cloudflare-worker/src/index.js`
  - `cloudflare-worker/wrangler.toml` (новые env: `SUPABASE_SERVICE_ROLE_KEY`,
    `SYNC_MAX_BODY_BYTES`, `SYNC_RATE_LIMIT_PER_MINUTE` — опционально)
- **Что сделать:**
  1. Лимит тела для sync (по умолчанию больше, чем у Gemini, например 1–2 МБ) через
     `SYNC_MAX_BODY_BYTES`; `413` при превышении. Валидация структуры `delta`
     (должен быть объект; коллекции — массивы либо отсутствуют) → `400`.
  2. Таймаут вызова RPC (переиспользовать `fetchWithTimeout`); `504` при превышении,
     `502` при недоступности Supabase.
  3. Различать коды ошибок RPC/Supabase и транслировать клиенту:
     - функция не найдена (`PGRST202`/`42883`) → `502` с `code: "SYNC_RPC_MISSING"`
       (клиент по нему делает fallback);
     - `401` от PostgREST (неверный service_role) → `502`/`500` «worker misconfigured»;
     - прочие → `502` с текстом.
  4. Идемпотентность: LWW-merge идемпотентен — повтор того же `delta` даёт тот же
     результат; зафиксировать, что клиент может безопасно повторять `POST` после
     сетевой ошибки/таймаута. Опционально логировать `X-Request-Id` (не обязателен для
     корректности).
  5. Отдельный/общий rate-limit на sync (чтобы Gemini-лимит не мешал синку) — решение
     зафиксировать в комментарии к env.
- **Критерий проверки:** превышение лимита тела → `413`; невалидный `delta` → `400`;
  отключённый/отсутствующий RPC → `502 SYNC_RPC_MISSING`; повторный `POST` с тем же
  `delta` не дублирует данные; `node --check cloudflare-worker/src/index.js`.
- **Команды проверки:** `node --check cloudflare-worker/src/index.js`; (при наличии node)
  `node --test cloudflare-worker/test/` — см. D2.

### [x] B3. Обновить README и wrangler под sync-эндпоинт

- **Приоритет:** MAJOR
- **Target files:**
  - `cloudflare-worker/README.md`
  - `cloudflare-worker/wrangler.toml`
- **Что сделать:** описать `/v1/sync` (контракт B1), обязательные секреты
  (`SUPABASE_SERVICE_ROLE_KEY`, `SUPABASE_URL`, `SUPABASE_ANON_KEY`), команды
  `wrangler secret put SUPABASE_SERVICE_ROLE_KEY` и `wrangler deploy`.
- **Критерий проверки:** README и комментарии в `wrangler.toml` отражают фактический
  контракт и порядок деплоя; `node --check` без изменений.
- **Команды проверки:** `node --check cloudflare-worker/src/index.js` (синтаксис не задет).

---

## Ветвь C — Клиент: переход на серверный merge + fallback

> Изменяется только клиентский код. Существующие тесты `test/sync_service_test.dart`
> должны остаться зелёными (fallback-путь покрывает старый контракт) либо быть
> точечно обновлены в D1 с обоснованием.

### [x] C1. Конфигурация Worker URL для sync

- **Приоритет:** MAJOR
- **Target files:**
  - `lib/services/keys_service.dart`
  - `.env.example` (описание переменной, без секретов)
- **Что сделать:** добавить чтение `SYNC_WORKER_URL` (приоритет: secure storage →
  `--dart-define` → `.env`), с дефолтом на известный хост Worker
  (`https://banquetos.pilot669966.workers.dev`). Возвращать нормализованный URL без
  завершающего `/`. Новые пакеты не добавляются.
- **Критерий проверки:** `KeysService` отдаёт URL из define/env/storage; при отсутствии —
  дефолт; `flutter analyze --no-pub lib/services/keys_service.dart`.
- **Команды проверки:** `flutter analyze --no-pub lib/services/keys_service.dart`.

### [x] C2. `SyncService`: отправка дельты на `/v1/sync`, применение ответа и курсор

- **Приоритет:** CRITICAL
- **Target files:**
  - `lib/services/sync_service.dart`
- **Что сделать:**
  1. Добавить путь «server merge»: в `_upload` (и `download`) вместо
     read→`_mergePayloads`→upsert выполнять:
     - собрать локальную дельту `db.exportDelta(since: cursor, includeLocalOnly: false)`;
     - `POST {worker}/v1/sync` с `Authorization: Bearer <access_token>`, телом
       `{delta, cursor}`; `GET /v1/sync` для pull (`download`);
     - применить ответ: если `payload` непустой — `await _applyRemote(payload)` (существующий
       `mergeAll`, сохраняет purge-защиту и LWW против более свежих локальных правок);
     - сохранить возвращённый `cursor` через `db.saveSyncCursor(...)`, затем `_markSynced()`,
       `_auth.reportOnline()`.
  2. Ввести отдельный `_sendToWorker` (аналог `_sendAuthorized`, но без `apikey`,
     с тем же продлением токена/401-повтором из B4); при этом текущая логика refresh/401
     сохраняется.
  3. Для `upload`/`syncNow` — тот же POST; для `download` — GET (pull). Пустое облако (B9):
     если сервер вернул пустой payload и есть локальные данные — сервер сам создаёт строку
     и сливает дельту (первичная выгрузка идёт тем же POST-merge), отдельной ветки не нужно.
  4. `_mergePayloads` остаётся как локальный запасной путь (fallback C3) — не удалять.
- **Критерий проверки:**
  - `upload`/`syncNow` отправляют ровно один `POST /v1/sync` с дельтой и применяют ответ;
  - повторный sync без локальных изменений не перезаписывает данные (дельта пустая);
  - курсор берётся из ответа сервера, а не только из локального времени.
- **Команды проверки:**
  - `flutter analyze --no-pub lib/services/sync_service.dart`
  - `flutter test test/sync_server_merge_test.dart` (D1)

### [x] C3. Fallback, совместимость и обработка ошибок (CRITICAL/стабильность)

- **Приоритет:** CRITICAL
- **Target files:**
  - `lib/services/sync_service.dart`
- **Что сделать:**
  1. Fallback на текущий путь (read→`_mergePayloads`→upsert в PostgREST) **только** когда
     серверный merge недоступен: `SYNC_WORKER_URL` не задан, либо Worker вернул
     `502 SYNC_RPC_MISSING` (функция не задеплоена). Это сохраняет работу со старым
     сервером/старыми клиентами и служит rollback.
  2. **Не** делать fallback на сетевых ошибках/таймауте/429 — это re-introduced бы окно
     гонки; вместо этого — понятная ошибка и повтор позже (существующий `_pendingUpload`).
  3. Различать ошибки в `SyncResult`: сеть (`Нет подключения…`), `429` (лимит/`Retry-After`),
     `401` (сессия истекла), `413`/`400` (неверный формат), `502/504` (сервер недоступен),
     `SYNC_RPC_MISSING` (запустить миграцию). Расширить `_httpError` под коды Worker.
  4. Обратная совместимость: формат `payload`/дельты не меняется — старые и новые
     устройства сходятся (обе стороны используют LWW по `updatedAt`).
- **Критерий проверки:**
  - При недоступном RPC клиент делает fallback на старый путь и синхронизация завершается;
  - при сетевой ошибке/таймауте fallback не выполняется, данные не перезаписываются;
  - сообщения об ошибках различимы по классу сбоя.
- **Команды проверки:**
  - `flutter analyze --no-pub lib/services/sync_service.dart`
  - `flutter test test/sync_server_merge_test.dart test/sync_service_test.dart` (D1)

---

## Ветвь D — Тесты

### [x] D1. Dart-тесты клиента (server merge + fallback)

- **Приоритет:** CRITICAL
- **Target files:**
  - `test/sync_server_merge_test.dart` (новый)
  - `test/sync_service_test.dart` (только при необходимости, без поломки существующих)
- **Что проверить (MockClient на `/v1/sync`):**
  - `upload`/`syncNow` шлют `POST /v1/sync` с `Authorization: Bearer` и дельтой; применяют
    возвращённый `payload` через `mergeAll`; сохраняют возвращённый `cursor`.
  - `download` использует `GET /v1/sync` и применяет payload.
  - Пустая дельта → сервер вернул изменения → они применены.
  - `502 SYNC_RPC_MISSING` → fallback на `/rest/v1/chef_sync_data` (GET→merge→POST).
  - Сетевая ошибка/таймаут → `ok=false`, `lastError` о сети, **без** fallback-запроса.
  - `429` → ошибка лимита; `401` → refresh и один повтор (переиспользовать существующие
    сценарии `_sendAuthorized` для нового `_sendToWorker`).
  - Существующие тесты `sync_service_test.dart` остаются зелёными.
- **Критерий проверки:** все перечисленные сценарии проходят; без регрессий.
- **Команды проверки:**
  - `flutter test test/sync_server_merge_test.dart test/sync_service_test.dart`

### [x] D2. JS-тесты Worker (при наличии Node)

- **Приоритет:** MAJOR (опционально, если Node доступен)
- **Target files:**
  - `cloudflare-worker/test/sync.test.js` (новый)
  - `cloudflare-worker/src/index.js` (вынести чистые функции merge/валидации в модуль,
    чтобы их можно было импортировать в тест)
- **Что проверить:** валидация `delta` (объект/массивы), маппинг ошибок RPC →
  `SYNC_RPC_MISSING`/`502`/`504`, отсутствие запроса к RPC при пустом/невалидном токене,
  проброс service_role-заголовков. (Полный `fetch`-стек — по возможности, через мок `fetch`.)
- **Критерий проверки:** `node --test` зелёный; `node --check cloudflare-worker/src/index.js`.
- **Команды проверки:** `node --check cloudflare-worker/src/index.js`; `node --test cloudflare-worker/test/`.

### [x] D3. SQL тест-план RPC

- **Приоритет:** CRITICAL
- **Target files:**
  - `docs/supabase_sync_merge_test.sql` (новый)
- **Что проверить (выполняется пользователем в Supabase SQL Editor, т.к. CI без БД):**
  - сценарии вставки двух устройств с разными/одинаковыми `updatedAt`, tombstone при
    равенстве, разные часовые пояса (UTC-нормализация), `settings` LWW, отсутствие
    `syncEnabled`, `ingredient_aliases`, пустая строка/первичная выгрузка.
  - `FOR UPDATE`: два конкурентных вызова (в двух сессиях) не теряют запись.
- **Критерий проверки:** каждый кейс возвращает ожидаемый `payload/cursor/applied`.
- **Команды проверки:** вручную в Supabase SQL Editor (пользователь); результат фиксируется
  в отчёте E2.

---

## Ветвь E — Раскатка, ручная проверка двух устройств, rollback

### [x] E1. Порядок раскатки и действия пользователя

- **Приоритет:** CRITICAL
- **Что сделать (последовательность):**
  1. **Пользователь:** выполнить `docs/supabase_sync_merge.sql` в Supabase SQL Editor
     (создание RPC + права). Проверить A2.
  2. **Пользователь:** `wrangler secret put SUPABASE_SERVICE_ROLE_KEY`, затем
     `wrangler deploy` (другие секреты уже есть). Проверить B1/B2.
  3. Затем релиз клиента (ветвь C). Старые клиенты продолжают работать на прежнем пути
     (обратная совместимость), новые — через `/v1/sync` с fallback.
- **Критерий проверки:** после шагов 1–2 `/v1/sync` отвечает; старый клиент по-прежнему
  синхронизируется; после шага 3 новый клиент использует серверный merge.
- **Команды проверки:** `node --check cloudflare-worker/src/index.js`; smoke-запрос к
  `/v1/sync` (см. E2).

### [x] E2. Ручная проверка на двух устройствах

- **Приоритет:** CRITICAL
- **Что проверить (чек-лист):**
  1. A и B изменяют **разные** записи офлайн → после sync обе правки сохранены на обоих.
  2. B меняет запись **позже** A → побеждает B (LWW) на обоих устройствах.
  3. Удаление на A (tombstone) не воскрешается на B.
  4. Повторный sync без изменений не перезаписывает данные (пустая дельта).
  5. Офлайн/таймаут → понятная ошибка, данные целы, повтор позже успешен.
  6. `syncEnabled` не переносится между устройствами.
  7. Fallback: откатить/удалить RPC (или вызвать до деплоя) → синк работает старым путём.
- **Критерий проверки:** все 7 пунктов проходят; SQL-тест D3 выполнен.
- **Команды проверки:** ручная проверка + при необходимости логи Worker.

### [x] E3. Обратная совместимость и rollback-план

- **Приоритет:** MAJOR
- **Target files:**
  - `docs/SUPABASE_SYNC_SETUP.md` (итоговое описание)
- **Что сделать:**
  1. Зафиксировать, что `payload`/схема `chef_sync_data` не меняются → старые и новые
     клиенты взаимно совместимы на уровне данных.
  2. Rollback-план: новый клиент при `SYNC_RPC_MISSING`/недоступном Worker автоматически
     возвращается на старый путь; откат Worker — передеплой предыдущей версии (без
     `/v1/sync`, клиент делает fallback); откат SQL — `drop function` (клиент делает fallback).
  3. Обновить `docs/SUPABASE_SYNC_SETUP.md`: раздел «Серверный merge», порядок миграции,
     поведение fallback.
- **Критерий проверки:** документация описывает rollback и совместимость; сценарий отката
  RPC не ломает синхронизацию (fallback срабатывает).
- **Команды проверки:** `flutter analyze --no-pub lib/services/sync_service.dart` (без правок);
  чтение docs.

---

## Этап F — Сборка / Интеграция

### [x] F1. Полный `flutter analyze` и код-ревью стыковки

- **Приоритет:** Обязательный этап
- **Target files:** весь проект (проверка, без правок)
- **Что сделать:**
  1. `flutter analyze --no-pub` по всему проекту — без ошибок.
  2. Загрузить скилл `code-review`: проверить стыковку A–E — единый LWW-контракт между
     SQL/Worker/клиентом, сохранение purge-защиты и `syncEnabled`-локальности, отсутствие
     новых зависимостей, fallback без re-открытия гонки, совместимость со старыми тестами.
  3. `node --check cloudflare-worker/src/index.js` (и `node --test` при наличии).
  4. После закрытия всех пунктов в первой строке `PLAN.md` проставить `STATUS: COMPLETED`.
- **Критерий проверки:** `flutter analyze --no-pub` — 0 ошибок; ревью пройдено, замечания
  устранены; JS-проверка зелёная.
- **Команды проверки:** `flutter analyze --no-pub`; `node --check cloudflare-worker/src/index.js`.

---

## Принятые решения и открытые вопросы

**Принятые решения:**
- Серверный merge — в Supabase (SQL RPC, `FOR UPDATE`), Worker — аутентифицирующий фасад
  с service_role и rate-limit; клиент говорит только с Worker для sync.
- Применение ответа на клиенте — через существующий `mergeAll` (сохраняет purge-защиту,
  LWW против поздних локальных правок и tombstone-семантику).
- `syncEnabled` остаётся локальным (не в payload, не в RPC).
- Fallback на старый путь — только при «серверный merge недоступен» (не при сетевых ошибках).

**Открытые вопросы (уточнить у пользователя перед/во время исполнения):**
1. Курсор: использовать серверный `cursor` (row `updated_at`) как есть, или с запасом на
   рассинхрон часов устройств (например, `min(now(), server_updated_at)` / client
   `syncStartedAt`)? Текущий план — серверный `cursor`, экспорт дельты по `>=` уже
   устойчив; при проблемах с «убегающими вперёд» часами устройства — вернуться к
   клиентскому `syncStartedAt` как к курсору.
2. Лимит тела sync (`SYNC_MAX_BODY_BYTES`): достаточно ли 1–2 МБ (payload может расти)?
3. Rate-limit sync отдельный или общий с Gemini?
4. Нужен ли Worker-эндпоинт `GET /v1/sync` (pull) или достаточно одного `POST` с пустой
   дельтой? (План предусматривает оба; `GET` — для `download()` без лишнего merge.)
5. Деплой Worker и добавление `SUPABASE_SERVICE_ROLE_KEY` выполняет пользователь — подтвердить
   доступ к Cloudflare/Supabase перед этапом B/E.
