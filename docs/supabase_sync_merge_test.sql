-- =============================================================================
-- BanquetOS: SQL тест-план для RPC public.chef_sync_merge (ветвь D, пункт D3)
-- -----------------------------------------------------------------------------
-- Назначение: воспроизводимая проверка серверного LWW-merge
-- `public.chef_sync_merge(p_user_id uuid, p_delta jsonb)` из
-- `docs/supabase_sync_merge.sql` (A1/A2).
--
-- Предусловия:
--   1. В БД уже выполнены `docs/supabase_sync_merge.sql` (функция и таблица
--      `public.chef_sync_data` созданы).
--   2. Скрипт запускается в Supabase SQL Editor от роли-владельца (postgres)
--      или от `service_role` / суперпользователя: после A2 выполнение RPC
--      разрешено только `service_role` (и владельцу), а `anon`/`authenticated`
--      получат ошибку прав. Также нужны права на `insert`/`delete` в
--      `auth.users` (для создания и удаления временного тестового
--      пользователя; SQL Editor от postgres/владельца их имеет) и на
--      `delete` тестовой строки в `public.chef_sync_data`.
--
-- Изоляция данных:
--   Используется только фиксированный тестовый UUID
--   `d3d3d3d3-0000-4000-8000-000000000003`; реальные пользователи не
--   затрагиваются. В начале скрипта идемпотентно создаётся временный
--   пользователь в `auth.users` с этим id (нужен из-за FK
--   `chef_sync_data.user_id -> auth.users(id)`); перед каждым кейсом
--   удаляется только тестовая строка `public.chef_sync_data`, а в конце
--   скрипта выполняется финальная очистка: удаляются тестовая строка и
--   временный пользователь `auth.users` (строка `chef_sync_data` удаляется
--   и каскадно по FK).
--
-- Как читать результат:
--   Каждый кейс — отдельный `DO $$ ... $$` блок. При несоответствии ожиданию
--   бросается исключение `CASE N FAILED: ...`; при успехе выводится
--   `NOTICE: CASE N PASSED ...`. Ожидаемые `payload`/`cursor`/`applied`
--   описаны в комментариях перед каждым блоком.
--
-- Замечание по формату ответа RPC:
--   `{payload, cursor, applied}`; `cursor` — ISO-8601 UTC с миллисекундами,
--   он же дублируется в `payload.syncedAt`. RPC всегда проставляет в `payload`
--   все пять коллекций-массивов (`products`, `recipes`, `orders`,
--   `menu_templates`, `ingredient_aliases`), даже если они не приходили.
-- =============================================================================


-- =============================================================================
-- ПОДГОТОВКА: временный тестовый пользователь в auth.users.
-- -----------------------------------------------------------------------------
-- Нужен, т.к. `public.chef_sync_data.user_id` ссылается на `auth.users(id)`
-- (FK `chef_sync_data_user_id_fkey`). Идемпотентно: повторный запуск не
-- падает, если пользователь уже создан. `encrypted_password` оставлен NULL,
-- чтобы не зависеть от pgcrypto; для NOT NULL-колонок Supabase с дефолтами
-- явно заданы пустые строки-токены.
-- =============================================================================
insert into auth.users (
  instance_id,
  id,
  aud,
  role,
  email,
  encrypted_password,
  email_confirmed_at,
  confirmation_token,
  confirmation_sent_at,
  recovery_token,
  email_change_token_new,
  email_change,
  email_change_confirm_status,
  raw_app_meta_data,
  raw_user_meta_data,
  created_at,
  updated_at
)
values (
  '00000000-0000-0000-0000-000000000000'::uuid,
  'd3d3d3d3-0000-4000-8000-000000000003'::uuid,
  'authenticated',
  'authenticated',
  'sync-test-d3@example.invalid',
  null,
  now(),
  '',
  now(),
  '',
  '',
  '',
  0,
  '{"provider":"email","providers":["email"]}'::jsonb,
  '{}'::jsonb,
  now(),
  now()
)
on conflict (id) do nothing;


-- =============================================================================
-- КЕЙС 1. Вставка с двух «устройств» с разными updatedAt -> побеждает новое.
-- -----------------------------------------------------------------------------
-- Ожидания:
--   1) Устройство A (10:00) создаёт p1 «Старое имя»: applied = 1.
--   2) Устройство B (10:05) меняет p1 «Новое имя»: applied = 1, в payload — B.
--   3) Устройство A со старой меткой (10:02) шлёт «Устаревшее имя»:
--      applied = 0, в payload остаётся «Новое имя», дублей p1 нет.
--   Ответ имеет ключи payload/cursor/applied; cursor = payload.syncedAt.
-- =============================================================================
do $$
declare
  v_u      uuid := 'd3d3d3d3-0000-4000-8000-000000000003'::uuid;
  v_res    jsonb;
  v_rec    jsonb;
  v_cursor text;
  v_row    jsonb;
begin
  delete from public.chef_sync_data where user_id = v_u;

  -- 1) Устройство A: первичная запись p1 (10:00 UTC).
  v_res := public.chef_sync_merge(v_u, '{
    "products": [
      {"id": "p1", "name": "Старое имя", "updatedAt": "2026-01-10T10:00:00.000Z"}
    ]
  }'::jsonb);

  if jsonb_typeof(v_res) <> 'object'
     or not (v_res ? 'payload')
     or not (v_res ? 'cursor')
     or not (v_res ? 'applied') then
    raise exception 'CASE 1 FAILED: неверная структура ответа: %', v_res;
  end if;
  if (v_res ->> 'applied')::int <> 1 then
    raise exception 'CASE 1 FAILED: A insert applied=% (ожидалось 1)', v_res ->> 'applied';
  end if;
  v_cursor := v_res ->> 'cursor';
  if v_cursor is null
     or v_cursor !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[.][0-9]{3}Z$'
     or v_cursor <> (v_res -> 'payload' ->> 'syncedAt') then
    raise exception 'CASE 1 FAILED: cursor/syncedAt некорректны: cursor=%, syncedAt=%',
      v_cursor, v_res -> 'payload' ->> 'syncedAt';
  end if;

  -- 2) Устройство B: более новая метка 10:05 UTC -> должно примениться.
  v_res := public.chef_sync_merge(v_u, '{
    "products": [
      {"id": "p1", "name": "Новое имя", "updatedAt": "2026-01-10T10:05:00.000Z"}
    ]
  }'::jsonb);

  if (v_res ->> 'applied')::int <> 1 then
    raise exception 'CASE 1 FAILED: B newer applied=% (ожидалось 1)', v_res ->> 'applied';
  end if;
  select e.el into v_rec
  from jsonb_array_elements(v_res -> 'payload' -> 'products') as e(el)
  where e.el ->> 'id' = 'p1'
  limit 1;
  if v_rec is null or v_rec ->> 'name' <> 'Новое имя' then
    raise exception 'CASE 1 FAILED: после B ожидалось «Новое имя», получено: %', v_rec;
  end if;

  -- 3) Устройство A со старой меткой 10:02 -> не должно перезаписать B.
  v_res := public.chef_sync_merge(v_u, '{
    "products": [
      {"id": "p1", "name": "Устаревшее имя", "updatedAt": "2026-01-10T10:02:00.000Z"}
    ]
  }'::jsonb);

  if (v_res ->> 'applied')::int <> 0 then
    raise exception 'CASE 1 FAILED: stale applied=% (ожидалось 0)', v_res ->> 'applied';
  end if;
  if jsonb_array_length(v_res -> 'payload' -> 'products') <> 1 then
    raise exception 'CASE 1 FAILED: дубликат p1 в products: %', v_res -> 'payload' -> 'products';
  end if;
  select e.el into v_rec
  from jsonb_array_elements(v_res -> 'payload' -> 'products') as e(el)
  where e.el ->> 'id' = 'p1'
  limit 1;
  if v_rec is null or v_rec ->> 'name' <> 'Новое имя' then
    raise exception 'CASE 1 FAILED: старая метка перезаписала новую: %', v_rec;
  end if;

  -- Сохранённая строка должна совпадать с возвращённым payload.
  select payload into v_row from public.chef_sync_data where user_id = v_u;
  if v_row is distinct from (v_res -> 'payload') then
    raise exception 'CASE 1 FAILED: сохранённый payload не совпадает с ответом RPC';
  end if;

  raise notice 'CASE 1 PASSED: LWW по разным updatedAt (побеждает более новая запись)';
end;
$$;


-- =============================================================================
-- КЕЙС 2. Одинаковые updatedAt -> tombstone приоритетнее живой записи.
-- -----------------------------------------------------------------------------
-- Ожидания (все метки = 2026-02-10T10:00:00.000Z):
--   1) Первая живая запись p2 создаётся: applied = 1.
--   2) Другая живая запись с тем же updatedAt: applied = 0, сохраняется первая.
--   3) Tombstone (deletedAt = та же метка): applied = 1, deletedAt непустой.
--   4) Живая запись с той же меткой поверх tombstone: applied = 0,
--      tombstone сохраняется (воскрешения нет).
-- =============================================================================
do $$
declare
  v_u   uuid := 'd3d3d3d3-0000-4000-8000-000000000003'::uuid;
  v_res jsonb;
  v_rec jsonb;
begin
  delete from public.chef_sync_data where user_id = v_u;

  -- 1) Живая запись p2.
  v_res := public.chef_sync_merge(v_u, '{
    "products": [
      {"id": "p2", "name": "Живая версия", "updatedAt": "2026-02-10T10:00:00.000Z"}
    ]
  }'::jsonb);
  if (v_res ->> 'applied')::int <> 1 then
    raise exception 'CASE 2 FAILED: первая живая запись applied=% (ожидалось 1)', v_res ->> 'applied';
  end if;

  -- 2) Живая запись с равной меткой -> не применяется.
  v_res := public.chef_sync_merge(v_u, '{
    "products": [
      {"id": "p2", "name": "Другая живая", "updatedAt": "2026-02-10T10:00:00.000Z"}
    ]
  }'::jsonb);
  if (v_res ->> 'applied')::int <> 0 then
    raise exception 'CASE 2 FAILED: live/live равенство applied=% (ожидалось 0)', v_res ->> 'applied';
  end if;
  select e.el into v_rec
  from jsonb_array_elements(v_res -> 'payload' -> 'products') as e(el)
  where e.el ->> 'id' = 'p2'
  limit 1;
  if v_rec is null or v_rec ->> 'name' <> 'Живая версия' then
    raise exception 'CASE 2 FAILED: при равенстве меток живая запись перезаписалась: %', v_rec;
  end if;

  -- 3) Tombstone с той же меткой -> приоритетнее живой записи.
  v_res := public.chef_sync_merge(v_u, '{
    "products": [
      {
        "id": "p2",
        "name": "Удалённая версия",
        "updatedAt": "2026-02-10T10:00:00.000Z",
        "deletedAt": "2026-02-10T10:00:00.000Z"
      }
    ]
  }'::jsonb);
  if (v_res ->> 'applied')::int <> 1 then
    raise exception 'CASE 2 FAILED: tombstone при равенстве applied=% (ожидалось 1)', v_res ->> 'applied';
  end if;
  select e.el into v_rec
  from jsonb_array_elements(v_res -> 'payload' -> 'products') as e(el)
  where e.el ->> 'id' = 'p2'
  limit 1;
  if v_rec is null
     or coalesce(v_rec ->> 'deletedAt', '') = ''
     or v_rec ->> 'name' <> 'Удалённая версия' then
    raise exception 'CASE 2 FAILED: tombstone не применён: %', v_rec;
  end if;

  -- 4) Живая запись с той же меткой поверх tombstone -> игнорируется.
  v_res := public.chef_sync_merge(v_u, '{
    "products": [
      {"id": "p2", "name": "Воскрешение", "updatedAt": "2026-02-10T10:00:00.000Z"}
    ]
  }'::jsonb);
  if (v_res ->> 'applied')::int <> 0 then
    raise exception 'CASE 2 FAILED: live поверх tombstone applied=% (ожидалось 0)', v_res ->> 'applied';
  end if;
  select e.el into v_rec
  from jsonb_array_elements(v_res -> 'payload' -> 'products') as e(el)
  where e.el ->> 'id' = 'p2'
  limit 1;
  if v_rec is null or coalesce(v_rec ->> 'deletedAt', '') = '' then
    raise exception 'CASE 2 FAILED: tombstone затёрт живой записью: %', v_rec;
  end if;

  raise notice 'CASE 2 PASSED: при равных updatedAt tombstone приоритетнее живой записи';
end;
$$;


-- =============================================================================
-- КЕЙС 3. Разные часовые пояса/смещения в updatedAt -> UTC-нормализация.
-- -----------------------------------------------------------------------------
-- Ожидания:
--   1) A: 2026-03-01T12:00:00+03:00 (= 09:00Z) живая запись p3: applied = 1.
--   2) B: 2026-03-01T02:00:00-07:00 (= те же 09:00Z) tombstone: applied = 1,
--      потому что после нормализации к UTC метки РАВНЫ, а tombstone приоритетнее.
--   3) C: 2026-03-01T09:00:00.000Z живая запись: applied = 0 (равный момент),
--      tombstone сохраняется.
--   4) D: 2026-03-01T04:00:00-07:00 (= 11:00Z) живая запись: applied = 1,
--      более новый момент побеждает tombstone.
-- =============================================================================
do $$
declare
  v_u   uuid := 'd3d3d3d3-0000-4000-8000-000000000003'::uuid;
  v_res jsonb;
  v_rec jsonb;
begin
  delete from public.chef_sync_data where user_id = v_u;

  -- 1) A: +03:00 -> 09:00 UTC.
  v_res := public.chef_sync_merge(v_u, '{
    "products": [
      {"id": "p3", "name": "A +03:00", "updatedAt": "2026-03-01T12:00:00+03:00"}
    ]
  }'::jsonb);
  if (v_res ->> 'applied')::int <> 1 then
    raise exception 'CASE 3 FAILED: A(+03:00) applied=% (ожидалось 1)', v_res ->> 'applied';
  end if;

  -- 2) B: -07:00, тот же момент 09:00 UTC -> tombstone должен победить.
  v_res := public.chef_sync_merge(v_u, '{
    "products": [
      {
        "id": "p3",
        "name": "B -07:00",
        "updatedAt": "2026-03-01T02:00:00-07:00",
        "deletedAt": "2026-03-01T02:00:00-07:00"
      }
    ]
  }'::jsonb);
  if (v_res ->> 'applied')::int <> 1 then
    raise exception 'CASE 3 FAILED: tombstone с другим смещением applied=% (ожидалось 1)', v_res ->> 'applied';
  end if;
  select e.el into v_rec
  from jsonb_array_elements(v_res -> 'payload' -> 'products') as e(el)
  where e.el ->> 'id' = 'p3'
  limit 1;
  if v_rec is null or coalesce(v_rec ->> 'deletedAt', '') = '' then
    raise exception 'CASE 3 FAILED: разные смещения одного момента не нормализованы к UTC: %', v_rec;
  end if;

  -- 3) C: точное UTC-представление того же момента -> не применяется.
  v_res := public.chef_sync_merge(v_u, '{
    "products": [
      {"id": "p3", "name": "C Z", "updatedAt": "2026-03-01T09:00:00.000Z"}
    ]
  }'::jsonb);
  if (v_res ->> 'applied')::int <> 0 then
    raise exception 'CASE 3 FAILED: C(Z) равен моменту, applied=% (ожидалось 0)', v_res ->> 'applied';
  end if;

  -- 4) D: 04:00-07:00 = 11:00Z -> новее, должна примениться.
  v_res := public.chef_sync_merge(v_u, '{
    "products": [
      {"id": "p3", "name": "D -07:00 = 11:00Z", "updatedAt": "2026-03-01T04:00:00-07:00"}
    ]
  }'::jsonb);
  if (v_res ->> 'applied')::int <> 1 then
    raise exception 'CASE 3 FAILED: D(11:00Z) applied=% (ожидалось 1)', v_res ->> 'applied';
  end if;
  select e.el into v_rec
  from jsonb_array_elements(v_res -> 'payload' -> 'products') as e(el)
  where e.el ->> 'id' = 'p3'
  limit 1;
  if v_rec is null
     or v_rec ->> 'name' <> 'D -07:00 = 11:00Z'
     or coalesce(v_rec ->> 'deletedAt', '') <> '' then
    raise exception 'CASE 3 FAILED: более новый момент с другим смещением не применён: %', v_rec;
  end if;

  raise notice 'CASE 3 PASSED: разные часовые пояса нормализуются к UTC';
end;
$$;


-- =============================================================================
-- КЕЙС 4. settings LWW + удаление локального syncEnabled.
-- -----------------------------------------------------------------------------
-- Ожидания:
--   1) Первые settings (10:00, baseMarkupPercent=100, syncEnabled=true):
--      applied = 1; в payload.settings нет syncEnabled; baseMarkupPercent=100.
--   2) Более новые (10:05, baseMarkupPercent=150, syncEnabled=false):
--      applied = 1; baseMarkupPercent=150; syncEnabled отсутствует.
--   3) Более старые (10:02, baseMarkupPercent=999): applied = 0; остаётся 150.
--   4) Равный updatedAt (10:05): applied = 0; существующее сохраняется.
--   5) Входящие settings без updatedAt: applied = 0; существующее сохраняется.
--   6) Legacy-строка с syncEnabled=true в существующем payload:
--      пустая дельта возвращает settings без syncEnabled, поля сохранены.
-- =============================================================================
do $$
declare
  v_u   uuid := 'd3d3d3d3-0000-4000-8000-000000000003'::uuid;
  v_res jsonb;
begin
  delete from public.chef_sync_data where user_id = v_u;

  -- 1) Первые настройки.
  v_res := public.chef_sync_merge(v_u, '{
    "settings": {
      "updatedAt": "2026-04-01T10:00:00.000Z",
      "baseMarkupPercent": 100,
      "syncEnabled": true
    }
  }'::jsonb);
  if (v_res ->> 'applied')::int <> 1 then
    raise exception 'CASE 4 FAILED: первые settings applied=% (ожидалось 1)', v_res ->> 'applied';
  end if;
  if (v_res -> 'payload' -> 'settings' ->> 'baseMarkupPercent')::numeric <> 100 then
    raise exception 'CASE 4 FAILED: baseMarkupPercent=% (ожидалось 100)', v_res -> 'payload' -> 'settings' ->> 'baseMarkupPercent';
  end if;
  if coalesce(jsonb_exists(v_res -> 'payload' -> 'settings', 'syncEnabled'), false) then
    raise exception 'CASE 4 FAILED: syncEnabled попал в payload.settings: %', v_res -> 'payload' -> 'settings';
  end if;

  -- 2) Более новые настройки (10:05).
  v_res := public.chef_sync_merge(v_u, '{
    "settings": {
      "updatedAt": "2026-04-01T10:05:00.000Z",
      "baseMarkupPercent": 150,
      "syncEnabled": false
    }
  }'::jsonb);
  if (v_res ->> 'applied')::int <> 1 then
    raise exception 'CASE 4 FAILED: новые settings applied=% (ожидалось 1)', v_res ->> 'applied';
  end if;
  if (v_res -> 'payload' -> 'settings' ->> 'baseMarkupPercent')::numeric <> 150 then
    raise exception 'CASE 4 FAILED: baseMarkupPercent=% (ожидалось 150)', v_res -> 'payload' -> 'settings' ->> 'baseMarkupPercent';
  end if;
  if coalesce(jsonb_exists(v_res -> 'payload' -> 'settings', 'syncEnabled'), false) then
    raise exception 'CASE 4 FAILED: syncEnabled попал в payload.settings: %', v_res -> 'payload' -> 'settings';
  end if;

  -- 3) Старые настройки (10:02) -> игнорируются.
  v_res := public.chef_sync_merge(v_u, '{
    "settings": {
      "updatedAt": "2026-04-01T10:02:00.000Z",
      "baseMarkupPercent": 999
    }
  }'::jsonb);
  if (v_res ->> 'applied')::int <> 0 then
    raise exception 'CASE 4 FAILED: старые settings applied=% (ожидалось 0)', v_res ->> 'applied';
  end if;
  if (v_res -> 'payload' -> 'settings' ->> 'baseMarkupPercent')::numeric <> 150 then
    raise exception 'CASE 4 FAILED: старые settings перезаписали существующие: %', v_res -> 'payload' -> 'settings';
  end if;

  -- 4) Равный updatedAt (10:05) -> сохраняется существующее.
  v_res := public.chef_sync_merge(v_u, '{
    "settings": {
      "updatedAt": "2026-04-01T10:05:00.000Z",
      "baseMarkupPercent": 999
    }
  }'::jsonb);
  if (v_res ->> 'applied')::int <> 0 then
    raise exception 'CASE 4 FAILED: равный updatedAt applied=% (ожидалось 0)', v_res ->> 'applied';
  end if;
  if (v_res -> 'payload' -> 'settings' ->> 'baseMarkupPercent')::numeric <> 150 then
    raise exception 'CASE 4 FAILED: при равенстве меток settings перезаписались: %', v_res -> 'payload' -> 'settings';
  end if;

  -- 5) Входящие settings без updatedAt -> сохраняется существующее.
  v_res := public.chef_sync_merge(v_u, '{
    "settings": {
      "baseMarkupPercent": 777
    }
  }'::jsonb);
  if (v_res ->> 'applied')::int <> 0 then
    raise exception 'CASE 4 FAILED: settings без updatedAt applied=% (ожидалось 0)', v_res ->> 'applied';
  end if;
  if (v_res -> 'payload' -> 'settings' ->> 'baseMarkupPercent')::numeric <> 150
     or (v_res -> 'payload' -> 'settings' ->> 'updatedAt') <> '2026-04-01T10:05:00.000Z' then
    raise exception 'CASE 4 FAILED: settings без метки затёрли существующие: %', v_res -> 'payload' -> 'settings';
  end if;

  -- 6) Нормализация legacy-настроек: syncEnabled в уже сохранённом payload.
  update public.chef_sync_data
  set payload = jsonb_build_object(
    'settings', jsonb_build_object(
      'updatedAt', '2026-04-01T10:05:00.000Z',
      'baseMarkupPercent', 150,
      'syncEnabled', true))
  where user_id = v_u;

  v_res := public.chef_sync_merge(v_u, '{}'::jsonb);
  if (v_res ->> 'applied')::int <> 0 then
    raise exception 'CASE 4 FAILED: пустая дельта applied=% (ожидалось 0)', v_res ->> 'applied';
  end if;
  if coalesce(jsonb_exists(v_res -> 'payload' -> 'settings', 'syncEnabled'), false) then
    raise exception 'CASE 4 FAILED: syncEnabled не удалён из существующих settings: %', v_res -> 'payload' -> 'settings';
  end if;
  if (v_res -> 'payload' -> 'settings' ->> 'baseMarkupPercent')::numeric <> 150 then
    raise exception 'CASE 4 FAILED: существующие поля settings потеряны: %', v_res -> 'payload' -> 'settings';
  end if;

  raise notice 'CASE 4 PASSED: settings LWW + syncEnabled всегда удаляется';
end;
$$;


-- =============================================================================
-- КЕЙС 5. ingredient_aliases — LWW по id (productId, updatedAt/deletedAt).
-- -----------------------------------------------------------------------------
-- Ожидания:
--   1) Первичная вставка двух алиасов (10:00): applied = 2.
--   2) Более новый алиас «сахар» (10:10, productId=prod-3): applied = 1,
--      «соль» (prod-2) не меняется.
--   3) Старый вариант «сахар» (10:05): applied = 0, остаётся prod-3.
--   4) Tombstone «сахар» с равной меткой 10:10: applied = 1, deletedAt непустой.
--   5) Живой алиас с той же меткой 10:10: applied = 0, tombstone сохраняется.
--   6) Записи с пустым/отсутствующим id пропускаются: applied = 0, размер = 2.
-- =============================================================================
do $$
declare
  v_u     uuid := 'd3d3d3d3-0000-4000-8000-000000000003'::uuid;
  v_res   jsonb;
  v_sugar jsonb;
  v_salt  jsonb;
begin
  delete from public.chef_sync_data where user_id = v_u;

  -- 1) Первичная вставка двух алиасов.
  v_res := public.chef_sync_merge(v_u, '{
    "ingredient_aliases": [
      {"id": "сахар", "productId": "prod-1", "updatedAt": "2026-05-01T10:00:00.000Z"},
      {"id": "соль",  "productId": "prod-2", "updatedAt": "2026-05-01T10:00:00.000Z"}
    ]
  }'::jsonb);
  if (v_res ->> 'applied')::int <> 2 then
    raise exception 'CASE 5 FAILED: первичные алиасы applied=% (ожидалось 2)', v_res ->> 'applied';
  end if;
  if jsonb_array_length(v_res -> 'payload' -> 'ingredient_aliases') <> 2 then
    raise exception 'CASE 5 FAILED: ожидалось 2 алиаса, получено: %', v_res -> 'payload' -> 'ingredient_aliases';
  end if;

  -- 2) Более новый алиас «сахар» (10:10) -> prod-3.
  v_res := public.chef_sync_merge(v_u, '{
    "ingredient_aliases": [
      {"id": "сахар", "productId": "prod-3", "updatedAt": "2026-05-01T10:10:00.000Z"}
    ]
  }'::jsonb);
  if (v_res ->> 'applied')::int <> 1 then
    raise exception 'CASE 5 FAILED: обновление сахара applied=% (ожидалось 1)', v_res ->> 'applied';
  end if;
  select e.el into v_sugar
  from jsonb_array_elements(v_res -> 'payload' -> 'ingredient_aliases') as e(el)
  where e.el ->> 'id' = 'сахар'
  limit 1;
  if v_sugar is null or v_sugar ->> 'productId' <> 'prod-3' then
    raise exception 'CASE 5 FAILED: сахар не обновился до prod-3: %', v_sugar;
  end if;
  select e.el into v_salt
  from jsonb_array_elements(v_res -> 'payload' -> 'ingredient_aliases') as e(el)
  where e.el ->> 'id' = 'соль'
  limit 1;
  if v_salt is null or v_salt ->> 'productId' <> 'prod-2' then
    raise exception 'CASE 5 FAILED: соль изменилась/потерялась: %', v_salt;
  end if;

  -- 3) Старый алиас «сахар» (10:05) -> игнорируется.
  v_res := public.chef_sync_merge(v_u, '{
    "ingredient_aliases": [
      {"id": "сахар", "productId": "prod-старый", "updatedAt": "2026-05-01T10:05:00.000Z"}
    ]
  }'::jsonb);
  if (v_res ->> 'applied')::int <> 0 then
    raise exception 'CASE 5 FAILED: старый алиас applied=% (ожидалось 0)', v_res ->> 'applied';
  end if;
  select e.el into v_sugar
  from jsonb_array_elements(v_res -> 'payload' -> 'ingredient_aliases') as e(el)
  where e.el ->> 'id' = 'сахар'
  limit 1;
  if v_sugar is null or v_sugar ->> 'productId' <> 'prod-3' then
    raise exception 'CASE 5 FAILED: старый алиас перезаписал новый: %', v_sugar;
  end if;

  -- 4) Tombstone «сахар» с меткой 10:10 -> равенство, tombstone побеждает.
  v_res := public.chef_sync_merge(v_u, '{
    "ingredient_aliases": [
      {
        "id": "сахар",
        "updatedAt": "2026-05-01T10:10:00.000Z",
        "deletedAt": "2026-05-01T10:10:00.000Z"
      }
    ]
  }'::jsonb);
  if (v_res ->> 'applied')::int <> 1 then
    raise exception 'CASE 5 FAILED: tombstone алиаса applied=% (ожидалось 1)', v_res ->> 'applied';
  end if;
  select e.el into v_sugar
  from jsonb_array_elements(v_res -> 'payload' -> 'ingredient_aliases') as e(el)
  where e.el ->> 'id' = 'сахар'
  limit 1;
  if v_sugar is null or coalesce(v_sugar ->> 'deletedAt', '') = '' then
    raise exception 'CASE 5 FAILED: tombstone алиаса не применён: %', v_sugar;
  end if;

  -- 5) Живой алиас с той же меткой 10:10 -> не воскрешает tombstone.
  v_res := public.chef_sync_merge(v_u, '{
    "ingredient_aliases": [
      {"id": "сахар", "productId": "prod-4", "updatedAt": "2026-05-01T10:10:00.000Z"}
    ]
  }'::jsonb);
  if (v_res ->> 'applied')::int <> 0 then
    raise exception 'CASE 5 FAILED: живой алиас поверх tombstone applied=% (ожидалось 0)', v_res ->> 'applied';
  end if;
  select e.el into v_sugar
  from jsonb_array_elements(v_res -> 'payload' -> 'ingredient_aliases') as e(el)
  where e.el ->> 'id' = 'сахар'
  limit 1;
  if v_sugar is null or coalesce(v_sugar ->> 'deletedAt', '') = '' then
    raise exception 'CASE 5 FAILED: tombstone алиаса затёрт: %', v_sugar;
  end if;

  -- 6) Записи без id / с пустым id пропускаются.
  v_res := public.chef_sync_merge(v_u, '{
    "ingredient_aliases": [
      {"id": "", "productId": "prod-x", "updatedAt": "2026-05-01T10:20:00.000Z"},
      {"productId": "prod-y", "updatedAt": "2026-05-01T10:20:00.000Z"}
    ]
  }'::jsonb);
  if (v_res ->> 'applied')::int <> 0
     or jsonb_array_length(v_res -> 'payload' -> 'ingredient_aliases') <> 2 then
    raise exception 'CASE 5 FAILED: записи без/с пустым id не пропущены: %', v_res;
  end if;

  raise notice 'CASE 5 PASSED: ingredient_aliases LWW по id с productId/updatedAt/deletedAt';
end;
$$;


-- =============================================================================
-- КЕЙС 6. Пустая строка / первичная выгрузка по несуществующему user_id.
-- -----------------------------------------------------------------------------
-- Ожидания:
--   1) Строки нет; вызов с delta = {} создаёт строку: applied = 0,
--      payload содержит 5 пустых массивов, курсор = payload.syncedAt.
--   2) После удаления строки первичная выгрузка (5 записей + settings)
--      создаёт строку и применяет всё: applied = 6; syncEnabled удалён.
--   3) Повторная отправка той же дельты идемпотентна: applied = 0, данные целы.
--   4) Пустая дельта на существующей строке: applied = 0, данные не стираются.
-- =============================================================================
do $$
declare
  v_u          uuid := 'd3d3d3d3-0000-4000-8000-000000000003'::uuid;
  v_res        jsonb;
  v_row_exists boolean;
  v_row_id     text;
  v_row_payload jsonb;
  v_row_updated timestamptz;
begin
  delete from public.chef_sync_data where user_id = v_u;

  -- 1) Несуществующий пользователь + пустая дельта -> создаётся строка.
  select exists(select 1 from public.chef_sync_data where user_id = v_u)
  into v_row_exists;
  if v_row_exists then
    raise exception 'CASE 6 FAILED: тестовая строка не удалена перед кейсом';
  end if;

  v_res := public.chef_sync_merge(v_u, '{}'::jsonb);
  if (v_res ->> 'applied')::int <> 0 then
    raise exception 'CASE 6 FAILED: пустая дельта applied=% (ожидалось 0)', v_res ->> 'applied';
  end if;
  if jsonb_typeof(v_res -> 'payload') <> 'object'
     or coalesce(jsonb_typeof(v_res -> 'payload' -> 'products'), '') <> 'array'
     or jsonb_array_length(v_res -> 'payload' -> 'products') <> 0
     or coalesce(jsonb_typeof(v_res -> 'payload' -> 'recipes'), '') <> 'array'
     or jsonb_array_length(v_res -> 'payload' -> 'recipes') <> 0
     or coalesce(jsonb_typeof(v_res -> 'payload' -> 'orders'), '') <> 'array'
     or jsonb_array_length(v_res -> 'payload' -> 'orders') <> 0
     or coalesce(jsonb_typeof(v_res -> 'payload' -> 'menu_templates'), '') <> 'array'
     or jsonb_array_length(v_res -> 'payload' -> 'menu_templates') <> 0
     or coalesce(jsonb_typeof(v_res -> 'payload' -> 'ingredient_aliases'), '') <> 'array'
     or jsonb_array_length(v_res -> 'payload' -> 'ingredient_aliases') <> 0 then
    raise exception 'CASE 6 FAILED: пустая дельта дала неожиданный payload: %', v_res -> 'payload';
  end if;
  if (v_res ->> 'cursor') is null
     or (v_res ->> 'cursor') <> (v_res -> 'payload' ->> 'syncedAt') then
    raise exception 'CASE 6 FAILED: cursor и syncedAt не совпадают: %', v_res;
  end if;
  select payload into v_row_payload from public.chef_sync_data where user_id = v_u;
  if v_row_payload is distinct from (v_res -> 'payload') then
    raise exception 'CASE 6 FAILED: строка не создана или payload не сохранён';
  end if;

  -- 2) Первичная выгрузка на несуществующий user_id после удаления строки.
  delete from public.chef_sync_data where user_id = v_u;

  v_res := public.chef_sync_merge(v_u, '{
    "products": [
      {"id": "p1", "name": "Первичный продукт", "updatedAt": "2026-06-01T10:00:00.000Z"}
    ],
    "recipes": [
      {"id": "r1", "name": "Первичный рецепт", "updatedAt": "2026-06-01T10:00:00.000Z"}
    ],
    "orders": [
      {"id": "o1", "status": "new", "updatedAt": "2026-06-01T10:00:00.000Z"}
    ],
    "menu_templates": [
      {"id": "m1", "name": "Шаблон", "updatedAt": "2026-06-01T10:00:00.000Z"}
    ],
    "ingredient_aliases": [
      {"id": "сахар", "productId": "p1", "updatedAt": "2026-06-01T10:00:00.000Z"}
    ],
    "settings": {
      "updatedAt": "2026-06-01T10:00:00.000Z",
      "baseMarkupPercent": 120,
      "syncEnabled": true
    }
  }'::jsonb);

  if (v_res ->> 'applied')::int <> 6 then
    raise exception 'CASE 6 FAILED: первичная выгрузка applied=% (ожидалось 6)', v_res ->> 'applied';
  end if;
  if jsonb_array_length(v_res -> 'payload' -> 'products') <> 1
     or jsonb_array_length(v_res -> 'payload' -> 'recipes') <> 1
     or jsonb_array_length(v_res -> 'payload' -> 'orders') <> 1
     or jsonb_array_length(v_res -> 'payload' -> 'menu_templates') <> 1
     or jsonb_array_length(v_res -> 'payload' -> 'ingredient_aliases') <> 1 then
    raise exception 'CASE 6 FAILED: коллекции первичной выгрузки не сохранились: %', v_res -> 'payload';
  end if;
  if coalesce(jsonb_exists(v_res -> 'payload' -> 'settings', 'syncEnabled'), false) then
    raise exception 'CASE 6 FAILED: syncEnabled попал в первичную выгрузку: %', v_res -> 'payload' -> 'settings';
  end if;

  select id, payload, updated_at
  into v_row_id, v_row_payload, v_row_updated
  from public.chef_sync_data
  where user_id = v_u;
  if v_row_id is distinct from v_u::text then
    raise exception 'CASE 6 FAILED: id строки=% (ожидалось %)', v_row_id, v_u::text;
  end if;
  if v_row_payload is distinct from (v_res -> 'payload') then
    raise exception 'CASE 6 FAILED: сохранённый payload не совпадает с ответом';
  end if;
  if to_char(v_row_updated at time zone 'utc',
             'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') <> (v_res ->> 'cursor') then
    raise exception 'CASE 6 FAILED: updated_at=% не соответствует cursor=%',
      v_row_updated, v_res ->> 'cursor';
  end if;

  -- 3) Идемпотентность: повтор той же дельты -> applied = 0.
  v_res := public.chef_sync_merge(v_u, '{
    "products": [
      {"id": "p1", "name": "Первичный продукт", "updatedAt": "2026-06-01T10:00:00.000Z"}
    ],
    "recipes": [
      {"id": "r1", "name": "Первичный рецепт", "updatedAt": "2026-06-01T10:00:00.000Z"}
    ],
    "orders": [
      {"id": "o1", "status": "new", "updatedAt": "2026-06-01T10:00:00.000Z"}
    ],
    "menu_templates": [
      {"id": "m1", "name": "Шаблон", "updatedAt": "2026-06-01T10:00:00.000Z"}
    ],
    "ingredient_aliases": [
      {"id": "сахар", "productId": "p1", "updatedAt": "2026-06-01T10:00:00.000Z"}
    ],
    "settings": {
      "updatedAt": "2026-06-01T10:00:00.000Z",
      "baseMarkupPercent": 120,
      "syncEnabled": true
    }
  }'::jsonb);
  if (v_res ->> 'applied')::int <> 0 then
    raise exception 'CASE 6 FAILED: повтор дельты applied=% (ожидалось 0)', v_res ->> 'applied';
  end if;

  -- 4) Пустая дельта на существующей строке: данные не стираются.
  v_res := public.chef_sync_merge(v_u, '{}'::jsonb);
  if (v_res ->> 'applied')::int <> 0
     or jsonb_array_length(v_res -> 'payload' -> 'products') <> 1
     or jsonb_array_length(v_res -> 'payload' -> 'ingredient_aliases') <> 1
     or (v_res -> 'payload' -> 'settings' ->> 'baseMarkupPercent')::numeric <> 120 then
    raise exception 'CASE 6 FAILED: пустая дельта изменила/стерла данные: %', v_res;
  end if;

  raise notice 'CASE 6 PASSED: пустая строка/первичная выгрузка/идемпотентность';
end;
$$;


-- =============================================================================
-- КЕЙС 7. FOR UPDATE: последовательная проверка + ручной конкурентный тест.
-- -----------------------------------------------------------------------------
-- Часть A (автоматическая, выполняется этим скриптом):
--   Два вызова RPC подряд от «устройства A» (conc-a) и «устройства B» (conc-b)
--   не теряют ни одну запись: оба applied = 1, в payload оба продукта.
--
-- Часть B (ручная, две независимые сессии — см. инструкцию ниже):
--   Сессия A открывает транзакцию, вызывает RPC (захватывает строку
--   `select ... for update`) и держит транзакцию ~5 секунд через pg_sleep(5).
--   В это время сессия B вызывает RPC с другой дельтой: она должна
--   ЗАБЛОКИРОВАТЬСЯ на `for update` до COMMIT сессии A, а после коммита
--   прочитать уже обновлённый payload и добавить свой продукт. Итог — оба
--   продукта; без FOR UPDATE сессия B могла бы смержить в устаревший снимок
--   и затереть запись A.
-- =============================================================================
do $$
declare
  v_u   uuid := 'd3d3d3d3-0000-4000-8000-000000000003'::uuid;
  v_r1  jsonb;
  v_r2  jsonb;
  v_ids jsonb;
begin
  delete from public.chef_sync_data where user_id = v_u;

  -- Часть A: последовательные вызовы двух «устройств».
  v_r1 := public.chef_sync_merge(v_u, '{
    "products": [
      {"id": "conc-a", "name": "Устройство A", "updatedAt": "2026-07-01T10:00:00.000Z"}
    ]
  }'::jsonb);
  v_r2 := public.chef_sync_merge(v_u, '{
    "products": [
      {"id": "conc-b", "name": "Устройство B", "updatedAt": "2026-07-01T10:00:05.000Z"}
    ]
  }'::jsonb);

  if (v_r1 ->> 'applied')::int <> 1 or (v_r2 ->> 'applied')::int <> 1 then
    raise exception 'CASE 7 FAILED: последовательные вызовы дали applied A=%, B=% (ожидалось 1 и 1)',
      v_r1 ->> 'applied', v_r2 ->> 'applied';
  end if;

  select jsonb_agg(e.el ->> 'id' order by e.el ->> 'id')
  into v_ids
  from jsonb_array_elements(v_r2 -> 'payload' -> 'products') as e(el);
  if v_ids is distinct from '["conc-a", "conc-b"]'::jsonb then
    raise exception 'CASE 7 FAILED: после двух вызовов ожидались conc-a и conc-b, получено: %', v_ids;
  end if;

  raise notice 'CASE 7A PASSED: последовательные merge двух устройств сохраняют обе записи';
end;
$$;


-- -----------------------------------------------------------------------------
-- КЕЙС 7, часть B — РУЧНАЯ ПРОВЕРКА FOR UPDATE (выполнить ПОСЛЕ скрипта,
-- в двух независимых сессиях: например, две вкладки SQL Editor или два psql;
-- в SQL Editor отправляйте блок целиком одним запросом, чтобы транзакция
-- удерживалась на время pg_sleep).
--
-- Шаг 0. Подготовка (в любой сессии; тестовый пользователь auth.users
--   удалён финальной очисткой скрипта, поэтому пересоздаём его идемпотентно):
--   insert into auth.users (
--     instance_id, id, aud, role, email, encrypted_password,
--     email_confirmed_at, confirmation_token, confirmation_sent_at,
--     recovery_token, email_change_token_new, email_change,
--     email_change_confirm_status, raw_app_meta_data, raw_user_meta_data,
--     created_at, updated_at)
--   values (
--     '00000000-0000-0000-0000-000000000000'::uuid,
--     'd3d3d3d3-0000-4000-8000-000000000003'::uuid,
--     'authenticated', 'authenticated', 'sync-test-d3@example.invalid',
--     null, now(), '', now(), '', '', '', 0,
--     '{"provider":"email","providers":["email"]}'::jsonb,
--     '{}'::jsonb, now(), now())
--   on conflict (id) do nothing;
--   delete from public.chef_sync_data
--   where user_id = 'd3d3d3d3-0000-4000-8000-000000000003'::uuid;
--
-- Шаг 1. Сессия A — запустить первой (удерживает блокировку ~5 секунд):
--   begin;
--   select public.chef_sync_merge(
--     'd3d3d3d3-0000-4000-8000-000000000003'::uuid,
--     '{"products":[{"id":"race-a","name":"A","updatedAt":"2026-07-01T11:00:00.000Z"}]}'::jsonb);
--   select pg_sleep(5);
--   commit;
--
-- Шаг 2. Сессия B — запустить сразу после старта сессии A (в течение 5 сек):
--   begin;
--   select public.chef_sync_merge(
--     'd3d3d3d3-0000-4000-8000-000000000003'::uuid,
--     '{"products":[{"id":"race-b","name":"B","updatedAt":"2026-07-01T11:00:05.000Z"}]}'::jsonb);
--   commit;
--
-- Ожидание:
--   * Сессия B ждёт завершения транзакции A (её длительность ~5 сек),
--     т.к. блокируется на `select payload ... for update`.
--   * B возвращает applied = 1 (её продукт добавлен к уже сохранённому A).
--   * Итог: в payload ОБА продукта, ничего не потеряно.
--
-- Наблюдение блокировки (опционально, третья сессия во время ожидания B):
--   select pid, state, wait_event_type, wait_event, query
--   from pg_stat_activity
--   where query ilike '%chef_sync_merge%';
--   -- У сессии B ожидаем wait_event_type = 'Lock' (или 'transactionid').
--
-- Проверка результата (после COMMIT обеих сессий):
--   select
--     jsonb_array_length(payload -> 'products') as products_count,
--     payload -> 'products' as products
--   from public.chef_sync_data
--   where user_id = 'd3d3d3d3-0000-4000-8000-000000000003'::uuid;
--   -- Ожидаем products_count = 2 и id = race-a, race-b.
--
-- Очистка после ручной проверки:
--   delete from public.chef_sync_data
--   where user_id = 'd3d3d3d3-0000-4000-8000-000000000003'::uuid;
--   delete from auth.users
--   where id = 'd3d3d3d3-0000-4000-8000-000000000003'::uuid;
-- -----------------------------------------------------------------------------


-- =============================================================================
-- ФИНАЛЬНАЯ ОЧИСТКА: удаляем тестовую строку и временного пользователя
-- (реальные данные не затронуты). Явное удаление строки chef_sync_data
-- оставлено до удаления пользователя, хотя FK-каскад удалил бы её сам.
-- =============================================================================
delete from public.chef_sync_data
where user_id = 'd3d3d3d3-0000-4000-8000-000000000003'::uuid;

delete from auth.users
where id = 'd3d3d3d3-0000-4000-8000-000000000003'::uuid;

do $$
declare
  v_left      int;
  v_user_left int;
begin
  select count(*) into v_left
  from public.chef_sync_data
  where user_id = 'd3d3d3d3-0000-4000-8000-000000000003'::uuid;

  select count(*) into v_user_left
  from auth.users
  where id = 'd3d3d3d3-0000-4000-8000-000000000003'::uuid;

  if v_left <> 0 then
    raise exception 'CLEANUP FAILED: осталась % тестовая строка(и)', v_left;
  end if;
  if v_user_left <> 0 then
    raise exception 'CLEANUP FAILED: остался временный пользователь auth.users';
  end if;

  raise notice 'CLEANUP OK: тестовая строка и временный пользователь удалены';
end;
$$;
