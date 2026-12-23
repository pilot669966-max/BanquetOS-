# BanquetOS — настройка прав доступа и лицензий (M1)

Пошаговая инструкция для production: таблицы Supabase, Cloudflare KV, деплой Worker
с эндпоинтами `/v1/entitlement`, `/v1/entitlement/activate`, `/auth/register`
и проверка.

Контракт и тарифы: `docs/MONETIZATION.md`.

## 1. Supabase: таблицы прав и ключей

1. Откройте Supabase Dashboard → SQL Editor → New query.
2. Вставьте содержимое `docs/supabase_entitlement.sql` и выполните (Run).
3. SQL создаёт:
   - `public.user_entitlements` — текущее право пользователя (`plan`, `expires_at`,
     `max_devices`, `ai_limit`, `ai_used`, `ai_period_start`, `revoked_at`);
   - `public.license_keys` — лицензионные ключи (хранится только SHA-256 хеш,
     привязка к `user_id` + `device_id`, срок, отзыв).
   - RLS включён на обеих таблицах, политик для `anon`/`authenticated` нет,
     доступ только у `service_role`.
4. Проверка в SQL Editor:

   ```sql
   select relrowsecurity from pg_class
   where oid in ('public.user_entitlements'::regclass, 'public.license_keys'::regclass);
   -- Ожидается: true, true

   select table_name, privilege_type, grantee
   from information_schema.role_table_grants
   where table_name in ('user_entitlements', 'license_keys')
   order by table_name, grantee;
   -- Ожидается: только service_role (и владелец), без anon/authenticated
   ```

5. Проверка, что клиент не может читать таблицы (anon REST):

   ```powershell
   Invoke-WebRequest -Uri "https://alugefsieqciabtbcmdo.supabase.co/rest/v1/user_entitlements?select=*" `
     -Headers @{ apikey = "<SUPABASE_ANON_KEY>" } | Select-Object StatusCode
   ```

   Ожидается `401`/`403` (или `200 []` без раскрытия данных — политик нет).
   Если видны строки — немедленно проверьте, что политика не была добавлена
   случайно, и повторите `revoke all ... from anon, authenticated`.

## 2. Cloudflare KV (`LICENSES_KV`)

KV хранит: `trial_used:<deviceId>` (навсегда, один trial на устройство),
`aicache:<sha256>` (кеш AI-ответов, TTL 30 дней), `replace_device:<userId>`
(история замен устройств для лимита 2 за 30 дней).

```powershell
cd cloudflare-worker
wrangler login
wrangler kv namespace create LICENSES_KV
```

Команда выведет `id = "<uuid>"`. Добавьте в `cloudflare-worker/wrangler.toml`:

```toml
[[kv_namespaces]]
binding = "LICENSES_KV"
id = "<uuid из вывода команды>"
```

Без `LICENSES_KV`:
- `POST /auth/register` вернёт `502 WORKER_MISCONFIGURED`;
- AI-маршруты (`/ai/generate`, `/v1beta/normalize-ingredients`) работают без
  проверки entitlement и без списания квоты (режим обратной совместимости для
  тестов/старых окружений). В production привязка KV обязательна.

## 3. Деплой Worker

```powershell
cd cloudflare-worker
npm install -g wrangler            # если ещё не установлен
wrangler secret put SUPABASE_URL
wrangler secret put SUPABASE_ANON_KEY
wrangler secret put SUPABASE_SERVICE_ROLE_KEY
wrangler secret put GEMINI_API_KEY
node --test test/*.test.js         # локальные тесты (55 шт.) перед деплоем
wrangler deploy
```

Секреты должны быть уже заданы из прошлых этапов — повторно вводить те же
значения не обязательно, но после добавления `[[kv_namespaces]]` нужен новый
`wrangler deploy`.

Примечание: `SUPABASE_SERVICE_ROLE_KEY` — это secret key `sb_secret_...`;
Worker передаёт новые ключи Supabase только в заголовке `apikey` (без
`Authorization: Bearer`). Он используется для чтения/записи `user_entitlements`,
`license_keys`, `user_devices` и `/v1/sync`.

## 4. Выдача лицензий (только вручную, не из приложения)

### 4.1 Выпустить ключ активации

В SQL Editor (замените ключ, тариф и срок):

```sql
insert into public.license_keys (key_hash, plan, duration_days, note)
values (
  encode(digest('BNQ-XXXX-XXXX-XXXX-XXXX', 'sha256'), 'hex'),
  'chef',
  365,
  'Клиент: название, счёт №...'
);
```

- `plan`: `start` | `chef` | `catering` | `unlimited`;
- `duration_days` — срок действия после активации (для `unlimited` можно `null`);
- `expires_at` — необязательный жёсткий дедлайн ключа (ISO/дата);
- открытый ключ клиенту передаётся один раз, в БД остаётся только SHA-256.

Клиент вводит ключ в приложении (экран paywall, ветвь M3) → приложение вызывает
`POST /v1/entitlement/activate` с `{ "license_key": "...", "device_id": "..." }`.

### 4.2 Выдать/продлить/отозвать тариф вручную

Готовые запросы — в конце `docs/supabase_entitlement.sql` (блок
«Администрирование»): выдача по email, продление на 30 дней, отзыв через
`revoked_at`, отзыв ключа. После изменения статус подтягивается при следующем
`GET /v1/entitlement` (клиент подтверждает статус сервером при наличии сети;
офлайн-кеш действует не более 7 дней по `docs/MONETIZATION.md`).

## 5. Проверка на production

1. Без JWT:

   ```powershell
   curl.exe -s -i "https://banquetos.pilot669966.workers.dev/v1/entitlement"
   ```

   Ожидается `401` (`Missing authorization token`).

2. С валидным access token (подставьте токен):
   - `GET /v1/entitlement` → `200` с `{ "entitlement": { "active": ..., "plan": ..., ... } }`;
   - у нового пользователя без записи в `user_entitlements` — `active: false`, `plan: null`;
   - после выдачи тарифа SQL-запросом — `active: true` с нужными `max_devices`/`ai_limit`.

3. Активация ключа:
   - неверный ключ → `404` и `"error":"LICENSE_NOT_FOUND"`;
   - ключ, привязанный к другому пользователю/устройству → `403 LICENSE_ALREADY_BOUND`;
   - отозванный → `409 LICENSE_REVOKED`; истёкший → `410 LICENSE_EXPIRED`;
   - при превышении `max_devices` → `403 DEVICE_LIMIT_EXCEEDED`;
   - успех → `200 { "entitlement": { "active": true, ... } }` и запись в
     `user_entitlements` + привязка в `license_keys`.

4. Регистрация trial:
   - `POST /auth/register` с `{email, password, device_id}` → `200` и
     `{ "session": {...}, "entitlement": { "plan": "trial", "ai_limit": 30, ... } }`
     (или `requires_email_confirmation: true`, если в Supabase включён Confirm email);
   - повторная регистрация с тем же `device_id` → `409 TRIAL_ALREADY_USED`.

5. AI-квота:
   - исчерпан `ai_limit` → `429` и `"error":"AI_QUOTA_EXCEEDED"` с `Retry-After`;
   - повтор идентичного запроса — ответ из `aicache:*` без списания квоты;
   - ошибка Gemini — списанная квота возвращается (`refundAiQuota`).

## 6. Ограничения и эксплуатация

- `trial_used:<deviceId>` и история `replace_device:<userId>` хранятся в KV
  без TTL (или с TTL 31 день у истории); очистка KV сбросит защиту от
  повторного trial и лимит замен — не выполняйте без необходимости.
- Отдельного админ-эндпоинта `POST /admin/license` в Worker нет: выдача и отзыв
  ключей/тарифов выполняются только через SQL Editor / service role
  (`docs/MONETIZATION.md`, раздел «Администрирование лицензий»).
- Срок trial/тарифа проверяется по UTC-времени Worker.
- При `expires_at = null` право бессрочно (тариф `unlimited`).
- Если Supabase вернул `404/PGRST205/42P01` по таблицам прав → Worker отвечает
  `502 ENTITLEMENT_STORE_MISSING`: примените `docs/supabase_entitlement.sql`.
