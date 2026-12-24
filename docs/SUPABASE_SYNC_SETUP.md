# Настройка облачной синхронизации Supabase для BanquetOS

Инструкция по настройке таблицы `chef_sync_data`, политик RLS, привязке
синхронизации к аккаунту Supabase Auth, переносу старых данных из кода кухни
«123» и продлению сессии.

Облачная синхронизация работает **только после входа в аккаунт** в карточке
«Аккаунт». Триал и сохранённая офлайн-сессия работают без облака.

## 1. Таблица `chef_sync_data` и RLS

Выполните SQL в **Supabase → SQL Editor**. Этот же запрос показывает кнопка
«SQL таблицы» в настройках приложения (`SyncService.createTableSql`) — SQL в
документе и в приложении совпадают дословно.

```sql
create table if not exists public.chef_sync_data (
  id text primary key,
  user_id uuid references auth.users(id) on delete cascade,
  payload jsonb,
  updated_at timestamptz
);
alter table public.chef_sync_data
  add column if not exists user_id uuid references auth.users(id) on delete cascade;
create unique index if not exists chef_sync_data_user_id_key
  on public.chef_sync_data (user_id);
alter table public.chef_sync_data enable row level security;
drop policy if exists "anon full access" on public.chef_sync_data;
drop policy if exists "owner full access" on public.chef_sync_data;
create policy "owner full access" on public.chef_sync_data
  for all to authenticated
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);
grant select, insert, update, delete on table public.chef_sync_data to authenticated;
```

Миграция идемпотентна: её можно выполнять повторно на существующей таблице.
Она добавляет колонку `user_id`, уникальный индекс на `user_id` (одна строка
синхронизации на аккаунт), включает RLS, удаляет старую анонимную политику
`anon full access` и создаёт политику владельца `owner full access`.

Назначение полей:

| Поле | Назначение |
|------|------------|
| `id` | Первичный ключ строки. Приложение записывает сюда `user_id` аккаунта. |
| `user_id` | UUID пользователя Supabase Auth (`auth.users.id`), уникальный. Владелец строки. |
| `payload` | JSONB со всеми данными приложения (продукты, рецепты, заказы, настройки и т. д.). |
| `updated_at` | Время последней загрузки в облако (UTC, `timestamptz`). |

### Проверка политик

После миграции убедитесь, что активна только политика владельца, а старой
анонимной политики нет:

```sql
select policyname, roles, cmd, qual, with_check
from pg_policies
where schemaname = 'public'
  and tablename = 'chef_sync_data';
```

Ожидаемый результат — одна строка `owner full access`:

- `roles` — `{authenticated}` (не `anon`, не `public`);
- `cmd` — `ALL`;
- `qual` и `with_check` — `(auth.uid() = user_id)`.

Также проверьте, что RLS включён и индекс создан:

```sql
select relname, relrowsecurity
from pg_class
where oid = 'public.chef_sync_data'::regclass;

select indexname
from pg_indexes
where schemaname = 'public'
  and tablename = 'chef_sync_data';
```

### Пояснение про `anon` и `authenticated`

- **`anon`-ключ (публичный `SUPABASE_ANON_KEY`)** передаётся приложением только
  в заголовке `apikey`. Он не даёт доступа к строкам `chef_sync_data`: политик
  для роли `anon` нет, RLS включён. Ключ `anon` — это идентификатор проекта, а
  не секрет пользователя; `service_role`-ключ в приложение передавать нельзя.
- **`authenticated`** — роль запроса, когда в заголовке
  `Authorization: Bearer <access_token>` передан действующий access-токен
  вошедшего пользователя. Политика `owner full access` разрешает читать,
  создавать, изменять и удалять только строки, где `auth.uid() = user_id`, то
  есть собственную строку аккаунта. Запросы без токена или с чужим `user_id`
  отклоняются.
- `grant select, insert, update, delete on table public.chef_sync_data to authenticated;`
  явно выдаёт права роли `authenticated` (дополнительно к RLS).
- `service_role` обходит RLS и используется только продавцом/администратором в
  SQL Editor или на сервере, но не в мобильном приложении.

### Конфигурация приложения

Приложение берёт `SUPABASE_URL` и `SUPABASE_ANON_KEY` из `flutter_secure_storage`
(экран настроек), затем из `--dart-define`, затем из `.env`:

```dotenv
SUPABASE_URL=https://<project-ref>.supabase.co
SUPABASE_ANON_KEY=<anon-key>
```

Для входа в аккаунт включите провайдер Email/Password в
**Authentication → Providers → Email** (подробнее — в
[`docs/SUPABASE_AUTH_SETUP.md`](SUPABASE_AUTH_SETUP.md)).

### Серверный merge (RPC `chef_sync_merge`)

Начиная с ветви B2 слияние выполняется **на сервере**, чтобы при одновременной
записи двух устройств ни одно изменение не терялось (закрывает окно гонки
read → merge → upsert). Клиент больше не читает полный `payload` и не мержит его
локально перед загрузкой — вместо этого он отправляет **дельту** изменений на
Worker, который вызывает RPC.

- **Файл миграции:** [`supabase_sync_merge.sql`](supabase_sync_merge.sql) —
  создаёт чистые функции-помощники `_chef_sync_*` и RPC
  `public.chef_sync_merge(p_user_id uuid, p_delta jsonb)` (`SECURITY DEFINER`,
  `FOR UPDATE`). RPC атомарно сливает дельту в существующий `payload` по правилам
  LWW (`updatedAt`/`deletedAt`), возвращает `{payload, cursor, applied}`.
- **Порядок выполнения SQL:** сначала раздел 1 (таблица + RLS), затем
  `supabase_sync_merge.sql` целиком (функции + в конце `revoke`/`grant` для
  `service_role`). Повторный запуск идемпотентен (`create or replace function`).
- **Права:** RPC исполнима только ролью `service_role` (Worker). Клиент напрямую
  вызывать её не может; `service_role` обходит RLS и используется **только** на
  сервере (Worker), в приложение не передаётся.
- **Проверка прав:**
  ```sql
  select grantee, privilege_type
  from information_schema.role_routine_grants
  where routine_name = 'chef_sync_merge';
  ```
  Ожидаем только `service_role` (и владельца), не `public`/`anon`/`authenticated`.
- **Обратная совместимость:** схема `chef_sync_data` и формат `payload` не
  меняются — старые клиенты продолжают работать прежним путём (read → merge →
  upsert в PostgREST) с тем же `payload`, а новые используют серверный merge с
  fallback на старый путь при недоступности RPC.

### Порядок раскатки

1. Выполните `supabase_sync_merge.sql` в SQL Editor (функции + права `service_role`).
2. Добавьте секрет Worker и задеплойте его:
   `wrangler secret put SUPABASE_SERVICE_ROLE_KEY`, затем `wrangler deploy`.
3. Выпустите клиент (ветвь C). Старые клиенты продолжают работать прежним путём,
   новые — через `/v1/sync` с fallback.

### Rollback и откат

Откат возможен на каждом уровне, данные при этом не теряются:

- **Клиент при недоступном серверном merge сам откатывается на старый путь.**
  Новый клиент использует fallback (read → merge → upsert в PostgREST) только
  когда `SYNC_WORKER_URL` не задан, либо Worker вернул `404` или `502` с
  `code: "SYNC_RPC_MISSING"`. На сетевых ошибках/таймауте/`429` fallback **не**
  выполняется — клиент сообщает об ошибке и повторяет позже (чтобы не открывать
  заново окно гонки).
- **Откат Worker:** передеплой предыдущей версии Worker (без `/v1/sync`). Клиент
  получит `404` и автоматически вернётся на старый путь.
- **Откат SQL:** `drop function if exists public.chef_sync_merge(uuid, jsonb);`
  Клиент получит `502 SYNC_RPC_MISSING` и вернётся на старый путь.
- **Совместимость данных:** `payload` и схема `chef_sync_data` не меняются, LWW
  по `updatedAt` одинаков на сервере и в клиенте — старые и новые устройства
  сходятся, независимо от того, какой путь использовался.

## 2. Как синхронизация привязана к аккаунту

- Сервис `SyncService` считает себя настроенным (`isConfigured`), только когда
  заданы URL и `anon`-ключ Supabase, пользователь вошёл в аккаунт
  (`AuthService.isLoggedIn`) и известен `user_id` (`AuthService.userId`).
- Каждая строка `chef_sync_data` принадлежит одному пользователю: связь по
  `user_id`, уникальный индекс `chef_sync_data_user_id_key` гарантирует одну
  строку на аккаунт. При загрузке приложение отправляет
  `id = user_id`, `user_id`, `payload`, `updated_at`.
- Заголовки запросов к Supabase:
  - `apikey: <SUPABASE_ANON_KEY>` — всегда `anon`-ключ;
  - `Authorization: Bearer <access_token>` — access-токен сессии аккаунта;
  - `Content-Type: application/json`;
  - `Prefer: resolution=merge-duplicates,return=minimal` — при загрузке
    (upsert по `user_id`).
- Загрузка: `POST /rest/v1/chef_sync_data?on_conflict=user_id`.
- Скачивание: `GET /rest/v1/chef_sync_data?user_id=eq.<uuid>&select=payload,updated_at`.
- Если в облаке для аккаунта ещё нет строки (пустой ответ `[]`), скачивание
  считается успешным no-op, после чего полная синхронизация `syncNow` переходит
  к загрузке локальных данных в строку аккаунта.
- Перед каждым запросом выполняется проверка/продление access-токена; при
  ответе `401` приложение один раз принудительно продлевает токен и повторяет
  запрос с новым токеном. Если токена/`refresh_token` нет или повтор снова
  вернул `401`/`403`, синхронизация завершается ошибкой «Сессия истекла —
  войдите в аккаунт заново.».
- Если строка «код кухни» больше не используется: полей кода кухни в UI и
  `SyncService` нет, синхронизация идёт только по аккаунту.

## 3. Перенос данных из старого кода «123»

Раньше данные лежали в строке с `id = '123'` (общий код кухни), у которой
`user_id is null`. Новое приложение эту строку не читает и не изменяет.

При первом входе в аккаунт:

1. `AuthService.signIn` сохраняет сессию и `user_id` аккаунта.
2. `SyncService` замечает смену `user_id` (`null → id`) и однократно запускает
   тихий `syncNow(silent: true)` **даже если тумблер автосинхронизации
   выключен**.
3. `syncNow` сначала скачивает строку аккаунта (`user_id = id`):
   - если строка аккаунта пустая (новый аккаунт) — скачивание успешно, затем
     локальные данные устройства загружаются в строку аккаунта;
   - если строка аккаунта уже есть — её данные сливаются с локальными, после
     чего локальные данные загружаются в облако.
4. В результате локальные данные устройства автоматически попадают в строку
   аккаунта. Старую строку `'123'` нужно удалить или привязать вручную.

### Шаг 1. Узнайте UUID пользователя

```sql
select id, email
from auth.users
where email = '<email-аккаунта>';
```

### Шаг 2. Выберите вариант ДО первого входа в аккаунт на устройстве

Рекомендуемый порядок — выполнить SQL миграции (раздел 1), затем действия ниже,
и только после этого входить в аккаунт в приложении.

**Вариант А — удалить старую строку «123» (локальные данные устройства
зальются в новый аккаунт при первом входе):**

```sql
delete from public.chef_sync_data where id = '123' and user_id is null;
```

**Вариант Б — привязать существующую строку «123» к аккаунту (облачные данные
кода «123» станут данными аккаунта):**

```sql
update public.chef_sync_data set user_id = '<uuid>' where id = '123';
```

После привязки строка принадлежит аккаунту, и при первом входе приложение
скачает её и сольёт с локальными данными. Если на устройстве есть более
свежие локальные данные, они применятся при слиянии и загрузке.

### Если вход уже выполнен и строка аккаунта создана

Уникальный индекс `chef_sync_data_user_id_key` не позволит привязать вторую
строку с тем же `user_id`, поэтому:

- если актуальны локальные данные/данные новой строки аккаунта — просто удалите
  старую строку:

  ```sql
  delete from public.chef_sync_data where id = '123' and user_id is null;
  ```

- если нужны данные старой строки «123» — удалите строку аккаунта (или
  скопируйте `payload` вручную), затем привяжите старую строку:

  ```sql
  delete from public.chef_sync_data where user_id = '<uuid>';
  update public.chef_sync_data set user_id = '<uuid>' where id = '123';
  ```

  Затем в приложении выйдите из аккаунта и войдите заново — сработает
  однократный тихий `syncNow` при входе, строка аккаунта будет скачана и
  применена. (Если старую строку привязали до первого входа, повторный вход не
  нужен: данные подхватятся при первом входе.)

> Не запускайте привязку (`update ... set user_id`) одновременно с уже
> существующей строкой аккаунта: сработает ограничение уникальности
> `chef_sync_data_user_id_key`. Сначала убедитесь, что строки с этим `user_id`
> нет: `select id, user_id from public.chef_sync_data where user_id = '<uuid>';`.

## 4. Сессия, продление токена и офлайн-поведение

### Хранение сессии

`AuthService` хранит в `flutter_secure_storage` (OS keystore):

- `auth_session_token` — access-токен;
- `auth_refresh_token` — refresh-токен для продления сессии;
- `auth_user_email` — email аккаунта;
- `auth_user_id` — UUID пользователя (`auth.users.id`);
- `auth_token_expires_at` — срок действия access-токена в формате ISO-8601 UTC.

Также сохраняются `auth_trial_started_at` и `auth_last_seen_at`; они не
относятся к сессии и не удаляются при выходе.

### Продление токена (`expires_at` / `refresh_token`)

- Срок access-токена берётся из ответа Supabase Auth (`expires_at` в
  Unix-секундах или `expires_in` в секундах). Для старых сессий без этих полей
  срок и `user_id` восстанавливаются из JWT access-токена (`exp` и `sub`).
- Продление запускается заранее — за 30 секунд до `expires_at`, а также
  принудительно при ответе Supabase `401`. Если срок неизвестен и принудительное
  продление не требуется, лишний сетевой запрос не выполняется.
- Запрос продления: `POST /auth/v1/token?grant_type=refresh_token` с
  `refresh_token`. Одновременные вызовы объединяются в один сетевой запрос.
- **Ротация `refresh_token`:** если Supabase вернул новый `refresh_token`, он
  сохраняется вместо старого; если ответ не содержит нового `refresh_token`,
  остаётся прежний. Вместе с ним обновляются access-токен, срок и `user_id`.
- Если продление не удалось (нет сети, ошибка сервера) — возвращается `false`,
  локальная сессия и вход не стираются; синхронизация сообщит об ошибке.
- **Старые сессии без `refresh_token`:** после обновления приложения у сессии
  может быть только `auth_session_token` (JWT). `user_id` и срок из него
  восстанавливаются, но продлить токен без `refresh_token` нельзя. После
  истечения access-токена синхронизация вернёт «Сессия истекла — войдите в
  аккаунт заново.»; локальная сессия сохраняется (офлайн-режим), а для
  синхронизации потребуется выйти и войти в аккаунт заново.
- Если во время запроса продления выполнен выход (`signOut`), результат
  продления не применяется.

### Офлайн-поведение

- Сессия сохраняется локально: после первого онлайн-входа приложение работает
  без интернета (триал и сохранённая офлайн-сессия доступны офлайн).
- Облачная синхронизация требует сети: загрузка, скачивание и продление токена
  выполняются сетевыми запросами к Supabase. При отсутствии сети синхронизация
  завершается ошибкой, локальные данные не теряются.
- При истёкшем access-токене без сети или без `refresh_token` приложение
  продолжает работать локально; после появления сети токен продлится
  автоматически, если `refresh_token` сохранён. Если `refresh_token` нет —
  нужно войти в аккаунт заново.

### Автосинхронизация, вход и выход

- Тумблер «Автосинхронизация» («Загружать изменения в аккаунт через 8 с после
  правок») доступен только после входа: без входа переключатель не меняет
  настройку и показывает подсказку «Войдите в аккаунт, чтобы включить
  синхронизацию». При включении с настроенным Supabase сразу выполняется
  синхронизация.
- При включённой автосинхронизации локальные правки загружаются в облако через
  8 секунд после изменения (таймер перезапускается при новых правках).
- При входе в аккаунт (смена `user_id` с `null` на id или на другой id)
  однократно выполняется тихий `syncNow` — скачивание строки аккаунта и загрузка
  локальных данных — даже при выключенном тумблере. События статуса без смены
  аккаунта (продление сессии, обновление статуса) синхронизацию не
  запускают.
- Выход из аккаунта останавливает автосинхронизацию и отменяет отложенный
  таймер, но **не удаляет локальные данные** на устройстве. Кнопки «В облако» и
  «Из облака» без входа неактивны.
- При выходе удаляются `auth_session_token`, `auth_refresh_token`,
  `auth_user_id`, `auth_token_expires_at` и `auth_user_email`;
  `auth_trial_started_at` и `auth_last_seen_at` сохраняются.

## 5. Резервное копирование

Серверные данные (`public.chef_sync_data`, `user_devices`,
`user_entitlements`, `license_keys` и `auth.users`) резервируются отдельно от
клиентского экспорта JSON. Настройка и проверка бэкапов Supabase (встроенные
бэкапы, PITR, ручной дамп, восстановление в тестовый проект) описаны в
[`BACKUP_SETUP.md`](BACKUP_SETUP.md).
