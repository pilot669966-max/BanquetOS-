# Gemini Proxy Worker (BanquetOS)

Защищённый прокси к Gemini API и синхронизация данных для приложения BanquetOS.

## Что проверяется

- Все запросы кроме `OPTIONS` обязаны иметь `Authorization: Bearer <Supabase JWT>`.
  - Нет заголовка/пустой токен → `401 {"error":"Missing authorization token"}`.
  - Токен не прошёл `GET ${SUPABASE_URL}/auth/v1/user` → `401 {"error":"Invalid or expired token"}`.
- Rate-limit по `user.id`: по умолчанию 30 запросов/минуту (`RATE_LIMIT_PER_MINUTE`) для Gemini-маршрутов и отдельный bucket для `/v1/sync` — по умолчанию 60 запросов/минуту (`SYNC_RATE_LIMIT_PER_MINUTE`). При превышении → `429 {"error":"Too many requests"}` с `Retry-After: 60`.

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
| `SUPABASE_ANON_KEY` | да | anon-ключ Supabase для запроса `/auth/v1/user` |
| `SUPABASE_SERVICE_ROLE_KEY` | да (для `/v1/sync`) | service-role ключ Supabase для RPC `chef_sync_merge` и чтения `chef_sync_data`; без него `/v1/sync` отвечает `502` |
| `GEMINI_API_KEY` | да (только для нормализации) | ключ Gemini API для `/v1beta/normalize-ingredients`; для `/v1beta/models...` и `/v1/sync` не требуется (клиент может передать `x-goog-api-key`) |
| `GEMINI_MODEL` | нет | модель нормализации (по умолчанию `gemini-2.5-flash`) |
| `RATE_LIMIT_PER_MINUTE` | нет | лимит Gemini-маршрутов на пользователя в минуту (по умолчанию `30`) |
| `SYNC_RATE_LIMIT_PER_MINUTE` | нет | отдельный лимит `/v1/sync` на пользователя в минуту (по умолчанию `60`), не зависит от `RATE_LIMIT_PER_MINUTE` |
| `SYNC_MAX_BODY_BYTES` | нет | лимит размера тела `POST /v1/sync` в байтах (по умолчанию `2097152` = 2 МБ) |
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

`SUPABASE_URL`, `SUPABASE_ANON_KEY` и `SUPABASE_SERVICE_ROLE_KEY` обязательны для работы `/v1/sync`. `GEMINI_API_KEY` нужен только для нормализации ингредиентов (`/v1beta/normalize-ingredients`).

Для `/v1/sync` в Supabase должны быть развёрнуты таблица `chef_sync_data` и RPC `public.chef_sync_merge`; иначе Worker вернёт `502` с `code: "SYNC_RPC_MISSING"`.

Клиентские запросы (`lib/services/gemini_service.dart`) должны передавать
`Authorization: Bearer <accessToken>` для `/v1beta/models...` и
`/v1beta/normalize-ingredients`. Для генерации клиент также передаёт
`x-goog-api-key`; если он не передан, Worker использует `GEMINI_API_KEY`.
