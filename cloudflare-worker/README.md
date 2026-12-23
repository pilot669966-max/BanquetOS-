# Gemini Proxy Worker (BanquetOS)

Защищённый прокси к Gemini API и синхронизация данных для приложения BanquetOS.

## Что проверяется

- Все запросы кроме `OPTIONS` и `/auth/*` обязаны иметь `Authorization: Bearer <Supabase JWT>`.
  - Нет заголовка/пустой токен → `401 {"error":"Missing authorization token"}`.
  - Токен не прошёл `GET ${SUPABASE_URL}/auth/v1/user` → `401 {"error":"Invalid or expired token"}`.
- Rate-limit по `user.id`: по умолчанию 30 запросов/минуту (`RATE_LIMIT_PER_MINUTE`) для Gemini-маршрутов и отдельный bucket для `/v1/sync` — по умолчанию 60 запросов/минуту (`SYNC_RATE_LIMIT_PER_MINUTE`). При превышении → `429 {"error":"Too many requests"}` с `Retry-After: 60`.
- Для `/auth/*` — отдельный rate-limit по IP (`CF-Connecting-IP`), по умолчанию 30 запросов/минуту (`AUTH_RATE_LIMIT_PER_MINUTE`).

## Worker-auth: `/auth/*`

Маршруты входа/обновления сессии для клиента (`lib/services/auth_service.dart`). Не требуют JWT (кроме `/auth/logout`), принимают только `POST` с JSON-телом.

| Маршрут | Тело | Ответ |
| --- | --- | --- |
| `POST /auth/login` | `{email, password, deviceId, deviceName?}` | `{access_token, refresh_token, expires_in, expires_at, token_type, device_id, user:{id,email}}` |
| `POST /auth/refresh` | `{refresh_token, deviceId}` | то же, что `login` |
| `POST /auth/replace-device` | `{email, password, deviceId, deviceName?}` | то же, что `login`; заменяет все прежние устройства пользователя на новое |
| `POST /auth/logout` | пустое тело, `Authorization: Bearer <access_token>` | `200 {"ok":true}` (best-effort отзыв в Supabase) |

- Учётные данные проверяются через Supabase Auth (`/auth/v1/token`).
- Привязки устройств хранятся в `public.user_devices` (SQL: `docs/supabase_auth_devices.sql`), доступ только через `SUPABASE_SERVICE_ROLE_KEY`.
- Лимит устройств на пользователя: `MAX_DEVICES_PER_USER` (по умолчанию `1`; `off` или `0` отключает проверку). Превышение → `403 {"error":"Device limit exceeded","code":"DEVICE_LIMIT_EXCEEDED"}`; выданная Supabase-сессия при этом отзывается (best-effort).
- `refresh` для устройства, которого нет в `public.user_devices` (заменено/удалено), → `403 DEVICE_LIMIT_EXCEEDED`.
- Если таблица `public.user_devices` не создана → `502 {"error":"...","code":"DEVICE_STORE_MISSING"}`.
- Ошибки: `400` — невалидный JSON/нет обязательных полей; `401 INVALID_CREDENTIALS` / `INVALID_REFRESH_TOKEN`; `429` — rate-limit; `502 WORKER_MISCONFIGURED` — не заданы ключи Supabase или service role отклонён; `504` — таймаут Supabase.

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
| `SUPABASE_SERVICE_ROLE_KEY` | да (для `/v1/sync` и `/auth/*`) | service-role ключ Supabase для RPC `chef_sync_merge`, чтения `chef_sync_data` и таблицы `public.user_devices`; без него `/v1/sync` и `/auth/*` отвечают `502` |
| `GEMINI_API_KEY` | да (для ИИ-маршрутов) | ключ Gemini API для `/v1beta/normalize-ingredients` и `/ai/generate`; для `/v1beta/models...` и `/v1/sync` не требуется (клиент может передать `x-goog-api-key`) |
| `GEMINI_MODEL` | нет | модель нормализации (по умолчанию `gemini-2.5-flash`) |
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
wrangler secret put SUPABASE_URL
wrangler secret put SUPABASE_ANON_KEY
wrangler secret put SUPABASE_SERVICE_ROLE_KEY
wrangler secret put GEMINI_API_KEY
wrangler deploy
```

`SUPABASE_URL`, `SUPABASE_ANON_KEY` и `SUPABASE_SERVICE_ROLE_KEY` обязательны для работы `/v1/sync` и `/auth/*`. `GEMINI_API_KEY` нужен только для нормализации ингредиентов (`/v1beta/normalize-ingredients`).

Для `/v1/sync` в Supabase должны быть развёрнуты таблица `chef_sync_data` и RPC `public.chef_sync_merge`; иначе Worker вернёт `502` с `code: "SYNC_RPC_MISSING"`.

Для `/auth/*` в Supabase должна быть создана таблица `public.user_devices` (выполнить `docs/supabase_auth_devices.sql` в SQL Editor); иначе Worker вернёт `502` с `code: "DEVICE_STORE_MISSING"`.

Клиентские запросы (`lib/services/gemini_service.dart`) должны передавать
`Authorization: Bearer <accessToken>` для `/v1beta/models...`,
`/v1beta/normalize-ingredients` и `POST /ai/generate`.
`POST /ai/generate` принимает `{ "model": "...", "contents": [...], "generationConfig": {...} }`
и возвращает `{ "text": "...", "candidates": [...], "model": "..." }`; тело до 20 МБ
(`AI_MAX_BODY_BYTES`) — для фото/PDF в base64. Для генерации через `/v1beta/models...`
клиент также передаёт `x-goog-api-key`; если он не передан, Worker использует `GEMINI_API_KEY`.
