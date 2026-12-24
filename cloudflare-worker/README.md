# Gemini Proxy Worker (BanquetOS)

Защищённый прокси к Gemini API и синхронизация данных для приложения BanquetOS.

## Что проверяется

- Все запросы кроме `OPTIONS` и `/auth/*` обязаны иметь `Authorization: Bearer <Supabase JWT>`.
  - Нет заголовка/пустой токен → `401 {"error":"Missing authorization token"}`.
  - Токен не прошёл `GET ${SUPABASE_URL}/auth/v1/user` → `401 {"error":"Invalid or expired token"}`.
- Rate-limit по `user.id`: по умолчанию 30 запросов/минуту (`RATE_LIMIT_PER_MINUTE`) для Gemini-маршрутов и отдельный bucket для `/v1/sync` — по умолчанию 60 запросов/минуту (`SYNC_RATE_LIMIT_PER_MINUTE`). При превышении → `429 {"error":"Too many requests"}` с `Retry-After: 60`.
- Для `/auth/*` — отдельный rate-limit по IP (`CF-Connecting-IP`), по умолчанию 30 запросов/минуту (`AUTH_RATE_LIMIT_PER_MINUTE`).
- При привязанном KV `LICENSES_KV` AI-маршруты (`/ai/generate`, `/v1beta/normalize-ingredients`) проверяют активный entitlement, списывают месячную/суммарную квоту и кешируются в KV (см. раздел «Права доступа и AI-квоты»). Без `LICENSES_KV` они работают в режиме обратной совместимости — без проверки права и квоты.

## Worker-auth: `/auth/*`

Маршруты регистрации/входа/обновления сессии для клиента (`lib/services/auth_service.dart`). Не требуют JWT (кроме `/auth/logout`), принимают только `POST` с JSON-телом.

| Маршрут | Тело | Ответ |
| --- | --- | --- |
| `POST /auth/register` | `{email, password, device_id, device_name?}` (также `deviceId`/`deviceName`), `password` от 6 символов | `200 {session, requires_email_confirmation, entitlement}`; при включённом Confirm email `session: null`, `requires_email_confirmation: true`. Создаёт trial: 14 дней, 1 устройство, 30 AI-запросов всего, и помечает устройство в KV `trial_used:<deviceId>` |
| `POST /auth/login` | `{email, password, deviceId, deviceName?}` | `{access_token, refresh_token, expires_in, expires_at, token_type, device_id, user:{id,email}}` |
| `POST /auth/refresh` | `{refresh_token, deviceId}` | то же, что `login` |
| `POST /auth/replace-device` | `{email, password, deviceId, deviceName?}` | то же, что `login`; заменяет все прежние устройства пользователя на новое. Не чаще 2 раз за 30 дней на пользователя (KV `replace_device:<userId>`), иначе `429 REPLACE_DEVICE_LIMIT` с `Retry-After` |
| `POST /auth/logout` | пустое тело, `Authorization: Bearer <access_token>` | `200 {"ok":true}` (best-effort отзыв в Supabase) |

- Учётные данные проверяются через Supabase Auth (`/auth/v1/token`, `/auth/v1/signup`).
- Привязки устройств хранятся в `public.user_devices` (SQL: `docs/supabase_auth_devices.sql`), доступ только через `SUPABASE_SERVICE_ROLE_KEY`.
- Лимит устройств на пользователя: `MAX_DEVICES_PER_USER` (по умолчанию `1`; `off` или `0` отключает проверку). Если у пользователя есть активный entitlement и `LICENSES_KV` привязан, берётся `max_devices` из тарифа (`unlimited` — без лимита). Превышение → `403 {"error":"Device limit exceeded","code":"DEVICE_LIMIT_EXCEEDED"}`; выданная Supabase-сессия при этом отзывается (best-effort).
- `refresh` для устройства, которого нет в `public.user_devices` (заменено/удалено), → `403 DEVICE_LIMIT_EXCEEDED`.
- Если таблица `public.user_devices` не создана → `502 {"error":"...","code":"DEVICE_STORE_MISSING"}`.
- Ошибки `/auth/*`: `400 INVALID_REQUEST` — невалидный JSON/нет обязательных полей/короткий пароль; `401 INVALID_CREDENTIALS` / `INVALID_REFRESH_TOKEN`; `409 TRIAL_ALREADY_USED` — trial на этом устройстве уже использован (`/auth/register`); `429` — rate-limit или `REPLACE_DEVICE_LIMIT`; `502 WORKER_MISCONFIGURED` — не заданы ключи Supabase/`LICENSES_KV` или service role отклонён (для `/auth/register` без `LICENSES_KV` — `{"error":"LICENSES_KV is not configured","code":"WORKER_MISCONFIGURED"}`); `502 KV_WRITE_FAILED` / `SIGNUP_FAILED`; `504` — таймаут Supabase. Формат ошибок: `{"error":"<КОД>","message":"..."}`.

## Удаление аккаунта

### `POST /v1/account/delete`

Необратимое удаление аккаунта текущего пользователя. Требует `Authorization: Bearer <Supabase JWT>` (как остальные `/v1/*`) и общего per-user rate-limit (`RATE_LIMIT_PER_MINUTE`). `userId` берётся **только из проверенного JWT**, поле `userId` в теле игнорируется.

Тело запроса (JSON):

```json
{ "confirm": "DELETE", "password": "<текущий пароль>" }
```

- `confirm` обязан быть строкой `"DELETE"`, `password` — непустой строкой; иначе `400 INVALID_REQUEST` (в т.ч. битый/пустой JSON).
- Пароль проверяется через Supabase Auth (`POST /auth/v1/token?grant_type=password` с email из `GET /auth/v1/user`). Полученная сессия сразу отзывается best-effort через `POST /auth/v1/logout`.
- Требуется `SUPABASE_SERVICE_ROLE_KEY` и корректный `SUPABASE_URL`; без `SUPABASE_URL`/`SUPABASE_ANON_KEY` → `502 WORKER_MISCONFIGURED` до проверки JWT, без `SUPABASE_SERVICE_ROLE_KEY` → `502 WORKER_MISCONFIGURED` после успешной проверки пароля (неверный пароль при этом всё равно даёт `401`) без каких-либо удалений.
- Очистка выполняется service-role запросами к Supabase REST (заголовки `apikey` и `Authorization: Bearer <service_role>`):
  1. `PATCH /rest/v1/license_keys?bound_user_id=eq.<userId>` → `{ "bound_user_id": null, "bound_device_id": null }` — строки лицензий **не удаляются** (учёт/антифрод), ключ только отвязывается;
  2. `DELETE /rest/v1/chef_sync_data?user_id=eq.<userId>`;
  3. `DELETE /rest/v1/user_devices?user_id=eq.<userId>`;
  4. `DELETE /rest/v1/user_entitlements?user_id=eq.<userId>`.
  - `404` на любом шаге допустим (идемпотентность). Любая другая ошибка → `502 ACCOUNT_DELETE_FAILED` (или `502 WORKER_MISCONFIGURED` при `401` от Supabase); пользователь Supabase Auth при этом **не удаляется**, чтобы повтор был безопасен.
- Пользователь Supabase Auth удаляется через `DELETE ${SUPABASE_URL}/auth/v1/admin/users/${encodeURIComponent(userId)}` с service-role ключом (admin API требует `service_role`, не anon). `200`/`204` — успех, `404` — уже удалён (идемпотентно), иная ошибка → `502`.
- При наличии `LICENSES_KV` best-effort удаляется только `replace_device:<userId>`. `trial_used:<deviceId>` (анти-абуз, не привязан к аккаунту) и `aicache:*` (TTL 30 дней) **не удаляются**.
- Ответ: `200 { "ok": true }`.
- Повторный вызов после успешного удаления вернёт неструктурированный `401` от общего JWT-фильтра (пользователь удалён) — это штатно и безопасно; клиент трактует такой ответ как истёкшую сессию (требует войти заново), а не как подтверждение удаления. Подтверждением считается только структурированный `200 { "ok": true }` (либо `{ "ok": true }` при повторе).

| Код | Ответ | Причина |
| --- | --- | --- |
| `200` | `{"ok":true}` | аккаунт и данные удалены (или уже были удалены) |
| `400` | `{"error":"INVALID_REQUEST","message":"..."}` | невалидный/пустой JSON, `confirm !== "DELETE"`, пустой/пробельный `password` |
| `401` | `{"error":"Missing authorization token"}` / `{"error":"Invalid or expired token"}` | нет/невалидный JWT, либо аккаунт уже удалён |
| `401` | `{"error":"Invalid login credentials","code":"INVALID_CREDENTIALS"}` | неверный пароль |
| `405` | `{"error":"Method not allowed"}` | метод не `POST` |
| `429` | `{"error":"Too many requests"}` | превышен `RATE_LIMIT_PER_MINUTE` |
| `502` | `{"error":"...","code":"WORKER_MISCONFIGURED"}` | нет/некорректен `SUPABASE_SERVICE_ROLE_KEY` или `SUPABASE_URL`, либо Supabase отклонил service-role (`401`) |
| `502` | `{"error":"...","code":"ACCOUNT_DELETE_FAILED"}` | ошибка очистки или admin API; пользователь Auth не удалён, повтор безопасен |

## Права доступа и AI-квоты (монетизация)

Контракт и тарифы: `docs/MONETIZATION.md`. Настройка Supabase/KV/деплоя: `docs/SUPABASE_ENTITLEMENT_SETUP.md`.

Хранение:
- `public.user_entitlements` — текущее право (`plan`, `expires_at`, `max_devices`, `ai_limit`, `ai_used`, `ai_period_start`, `revoked_at`), одна строка на пользователя; RLS + доступ только `service_role`.
- `public.license_keys` — SHA-256 хеш ключа активации, тариф, срок, привязка `bound_user_id`/`bound_device_id`, `revoked_at`.
- KV `LICENSES_KV`: `trial_used:<deviceId>` (постоянно), `aicache:<sha256>` (TTL 30 дней), `replace_device:<userId>` (JSON-массив меток времени замен).

| Маршрут | Тело | Ответ |
| --- | --- | --- |
| `GET /v1/entitlement` | — (нужен JWT) | `200 {"entitlement":{active, plan, expires_at, source, max_devices, ai_limit, ai_used, ai_period_start, checked_at}}` |
| `POST /v1/entitlement/activate` | `{license_key, device_id}` (нужен JWT) | `200 {"entitlement":{...}}`; привязывает ключ к пользователю/устройству и создаёт/обновляет право. Смена тарифа сбрасывает `ai_used` в 0 |

- Активные тарифы: `trial` (1 устройство, 30 AI всего), `start` (1, 300/мес), `chef` (3, 1000/мес), `catering` (10, 3000/мес), `unlimited` (без лимитов, `-1`). Просроченный или отозванный (`revoked_at`) entitlement → `active: false, plan: null`.
- Месячный счётчик AI для платных тарифов сбрасывается в начале календарного месяца UTC; у `trial` — суммарный за 14 дней. Повторная идемпотентная активация тем же пользователем/устройством возвращает текущее право без перезаписи срока.
- Коды ошибок (`{"error":"<КОД>","message":"..."}`): `400 INVALID_REQUEST` — нет `license_key`/`device_id`; `404 LICENSE_NOT_FOUND`; `409 LICENSE_REVOKED`; `410 LICENSE_EXPIRED`; `403 LICENSE_ALREADY_BOUND` — ключ привязан к другому пользователю или устройству (в т.ч. при гонке); `403 DEVICE_LIMIT_EXCEEDED` — в аккаунте уже `max_devices` устройств; `502 ENTITLEMENT_STORE_MISSING` — таблицы не созданы (`docs/supabase_entitlement.sql`); `502 WORKER_MISCONFIGURED` — service role отклонён/не задан.

AI-маршруты при наличии `LICENSES_KV`:
- Сначала проверяется кеш `aicache:<sha256>` (для `/ai/generate` — с учётом модели и тела запроса, для `/v1beta/normalize-ingredients` — тела). Попадание в кеш возвращает ответ без вызова Gemini и без списания квоты.
- Затем атомарно списывается 1 AI-запрос: нет активного права → `403 ENTITLEMENT_REQUIRED`; исчерпан лимит → `429 AI_QUOTA_EXCEEDED` с `Retry-After` (до начала следующего месяца UTC или до конца trial); конкурентное обновление не удалось за 2 попытки → `429 RATE_LIMITED`.
- При ошибке Gemini, пустом или нераспарсенном ответе списанная квота возвращается (best-effort). Успешный ответ кешируется в KV на 30 дней.
- Без `LICENSES_KV` квота и entitlement не проверяются (обратная совместимость); `/auth/register` при этом возвращает `502 WORKER_MISCONFIGURED`.

## Эндпоинт `/v1/sync`

Синхронизация данных пользователя с Supabase. Требует `Authorization: Bearer <Supabase JWT>` (как и остальные маршруты). Для обоих методов используется `SUPABASE_SERVICE_ROLE_KEY` (запросы к Supabase идут от имени сервисной роли, пользователь определяется по JWT).

### `POST /v1/sync` — merge дельты

Тело запроса:

```json
{ "delta": { "products": [], "recipes": [], "orders": [], "menu_templates": [], "ingredient_aliases": [], "settings": {} } }
```

- `delta` — обязательный объект.
- Коллекции `products`, `recipes`, `orders`, `menu_templates`, `ingredient_aliases` (если присутствуют) — массивы.
- `settings` (если присутствует) — объект.

Worker вызывает RPC `POST /rest/v1/rpc/chef_sync_merge` с `{ p_user_id, p_delta }`. Merge идемпотентен (LWW + `FOR UPDATE` в RPC), поэтому `POST` можно безопасно повторять после сетевой ошибки или таймаута.

Ответ `200`: `{ "payload": {...}, "cursor": "<updated_at ISO-UTC>", "applied": ... }` — тело ответа RPC возвращается как есть.

### `GET /v1/sync` — pull-only

Возвращает `200`: `{ "payload": {...}, "cursor": "<updated_at ISO-UTC>" }`. Если данных пользователя ещё нет — `{ "payload": {}, "cursor": null }`. `cursor` — значение `updated_at` в ISO-UTC.

### Коды ошибок

| Код | Тело | Причина |
| --- | --- | --- |
| `200` | `{payload, cursor}` / `{payload, cursor, applied}` | успех |
| `400` | `{"error":"Invalid JSON body"}` / `{"error":"delta ..."}` | невалидный JSON или структура `delta` |
| `401` | `{"error":"Missing authorization token"}` / `{"error":"Invalid or expired token"}` | нет/невалидный JWT |
| `405` | `{"error":"Method not allowed"}` | метод не `GET`/`POST` |
| `413` | `{"error":"Request body too large"}` | тело `POST` больше `SYNC_MAX_BODY_BYTES` |
| `429` | `{"error":"Too many requests"}` | превышен `SYNC_RATE_LIMIT_PER_MINUTE` |
| `502` | `{"error":"...","code":"SYNC_RPC_MISSING"}` | RPC `chef_sync_merge` не задеплоен в Supabase (`404`/`PGRST202`/`42883`) |
| `502` | `{"error":"...","code":"WORKER_MISCONFIGURED"}` | не задан `SUPABASE_SERVICE_ROLE_KEY` или Supabase отклонил его (`401`); для `POST` (для `GET` без ключа — `502` без `code`) |
| `502` | `{"error":"..."}` | Supabase/RPC недоступен или вернул ошибку |
| `504` | `{"error":"... timed out"}` | таймаут запроса к Supabase (`UPSTREAM_TIMEOUT_MS`, по умолчанию 25 с) |

## Переменные окружения

| Переменная | Обязательна | Назначение |
| --- | --- | --- |
| `SUPABASE_URL` | да | URL проекта Supabase, например `https://xxxx.supabase.co` |
| `SUPABASE_ANON_KEY` | да | anon-ключ Supabase для `/auth/v1/user` и `/auth/*` (token grant) |
| `SUPABASE_SERVICE_ROLE_KEY` | да (для `/v1/sync`, `/v1/account/delete`, `/auth/*` и entitlement) | service-role ключ Supabase для RPC `chef_sync_merge`, чтения `chef_sync_data` и таблиц `public.user_devices`, `public.user_entitlements`, `public.license_keys`, а также очистки при удалении аккаунта и `DELETE /auth/v1/admin/users/{id}`; без него `/v1/sync`, `/v1/account/delete`, `/auth/*` и `/v1/entitlement*` отвечают `502` |
| `LICENSES_KV` | да (для `/auth/register`, AI-квот и лимита замен) | KV namespace (binding), хранит `trial_used:*`, `aicache:*`, `replace_device:*`; при отсутствии `/auth/register` → `502 WORKER_MISCONFIGURED`, AI-маршруты идут без проверки entitlement/квоты |
| `GEMINI_API_KEY` | да (для ИИ-маршрутов) | ключ Gemini API для `/v1beta/normalize-ingredients` и `/ai/generate`; для `/v1beta/models...` и `/v1/sync` не требуется (клиент может передать `x-goog-api-key`) |
| `GEMINI_MODEL` | нет | модель нормализации (по умолчанию `gemini-3.5-flash-lite`) |
| `RATE_LIMIT_PER_MINUTE` | нет | лимит Gemini-маршрутов на пользователя в минуту (по умолчанию `30`) |
| `SYNC_RATE_LIMIT_PER_MINUTE` | нет | отдельный лимит `/v1/sync` на пользователя в минуту (по умолчанию `60`), не зависит от `RATE_LIMIT_PER_MINUTE` |
| `SYNC_MAX_BODY_BYTES` | нет | лимит размера тела `POST /v1/sync` в байтах (по умолчанию `2097152` = 2 МБ) |
| `AUTH_RATE_LIMIT_PER_MINUTE` | нет | лимит `/auth/*` на IP в минуту (по умолчанию `30`) |
| `MAX_DEVICES_PER_USER` | нет | лимит устройств на пользователя (по умолчанию `1`; `off` или `0` отключает проверку) |
| `MAX_BODY_BYTES` | нет | лимит размера тела прочих запросов в байтах (по умолчанию `262144` = 256 КБ) |
| `UPSTREAM_TIMEOUT_MS` | нет | таймаут запросов к upstream в мс (по умолчанию `25000`) |
| `ALLOWED_ORIGINS` | нет | список разрешённых origin через запятую (по умолчанию `https://pilot669966-max.github.io`) |

## Деплой

```powershell
cd cloudflare-worker
npm install -g wrangler   # если ещё не установлен
wrangler login
wrangler kv namespace create LICENSES_KV   # id → [[kv_namespaces]] в wrangler.toml
wrangler secret put SUPABASE_URL
wrangler secret put SUPABASE_ANON_KEY
wrangler secret put SUPABASE_SERVICE_ROLE_KEY
wrangler secret put GEMINI_API_KEY
wrangler deploy
```

Для KV добавьте в `wrangler.toml` (id из вывода `wrangler kv namespace create LICENSES_KV`):

```toml
[[kv_namespaces]]
binding = "LICENSES_KV"
id = "<uuid>"
```

Подробная пошаговая инструкция (SQL, проверки, выдача лицензий) — `docs/SUPABASE_ENTITLEMENT_SETUP.md`.

`SUPABASE_URL`, `SUPABASE_ANON_KEY` и `SUPABASE_SERVICE_ROLE_KEY` обязательны для работы `/v1/sync`, `/auth/*` и `/v1/entitlement*`. `GEMINI_API_KEY` нужен только для нормализации ингредиентов (`/v1beta/normalize-ingredients`) и `POST /ai/generate`.

Для `/v1/sync` в Supabase должны быть развёрнуты таблица `chef_sync_data` и RPC `public.chef_sync_merge`; иначе Worker вернёт `502` с `code: "SYNC_RPC_MISSING"`.

Для `/auth/*` в Supabase должна быть создана таблица `public.user_devices` (выполнить `docs/supabase_auth_devices.sql` в SQL Editor); иначе Worker вернёт `502` с `code: "DEVICE_STORE_MISSING"`.

Для монетизации в Supabase должны быть созданы таблицы `public.user_entitlements` и `public.license_keys` (выполнить `docs/supabase_entitlement.sql` в SQL Editor); иначе Worker вернёт `502` с `code: "ENTITLEMENT_STORE_MISSING"`.

Клиентские запросы (`lib/services/gemini_service.dart`) должны передавать
`Authorization: Bearer <accessToken>` для `/v1beta/models...`,
`/v1beta/normalize-ingredients` и `POST /ai/generate`.
`POST /ai/generate` принимает `{ "model": "...", "contents": [...], "generationConfig": {...} }`
и возвращает `{ "text": "...", "candidates": [...], "model": "..." }`; тело до 20 МБ
(`AI_MAX_BODY_BYTES`) — для фото/PDF в base64. Для генерации через `/v1beta/models...`
клиент также передаёт `x-goog-api-key`; если он не передан, Worker использует `GEMINI_API_KEY`.
