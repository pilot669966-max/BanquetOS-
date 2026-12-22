-- =============================================================================
-- BanquetOS: серверный атомарный LWW-merge синхронизации (ветвь A, пункт A1)
-- -----------------------------------------------------------------------------
-- Назначение: перенести LWW-слияние с клиента на сервер, чтобы при одновременной
-- записи двух устройств merge был атомарным и ни одно изменение не терялось
-- (закрывает окно гонки read -> merge -> upsert).
--
-- Предусловие: таблица `public.chef_sync_data` уже создана (см.
-- `docs/SUPABASE_SYNC_SETUP.md`, раздел 1). Схема строки не меняется:
--   id text, user_id uuid (unique), payload jsonb, updated_at timestamptz.
--
-- Что создаёт этот файл:
--   * вспомогательные чистые функции `public._chef_sync_*` (парсинг меток,
--     сравнение LWW, формат ISO) — без доступа к данным;
--   * RPC `public.chef_sync_merge(p_user_id uuid, p_delta jsonb)` — SECURITY
--     DEFINER, сериализует одновременные merge по `FOR UPDATE` и строит новый
--     `payload` по правилам LWW.
--
-- ВАЖНО: в конце файла права ограничиваются ролью `service_role` (A2):
-- `revoke execute ... from public, anon, authenticated` + `grant execute ...
-- to service_role`. RPC исполним только Worker-ом с service_role-ключом.
--
-- Миграция идемпотентна: `create or replace function` можно выполнять повторно.
-- =============================================================================


-- -----------------------------------------------------------------------------
-- Парсинг метки времени из jsonb (строка ISO-8601, как пишет клиент через
-- `DateTime.toIso8601String()`). Возвращает timestamptz в UTC или NULL, если
-- значения нет/оно не парсится. Числовые epoch-значения клиент не отправляет
-- (в payload всегда ISO-строки), поэтому числа здесь не разбираются.
-- -----------------------------------------------------------------------------
create or replace function public._chef_sync_parse_ts(v jsonb)
returns timestamptz
language plpgsql
immutable
as $$
begin
  if v is null or jsonb_typeof(v) = 'null' then
    return null;
  end if;
  return (v #>> '{}')::timestamptz;
exception when others then
  return null;
end;
$$;

-- -----------------------------------------------------------------------------
-- Актуальная метка записи для LWW: greatest(updatedAt, deletedAt) с обходом
-- NULL (аналог `DatabaseService._recordTimestamp` / `SyncService._entryTimestamp`).
-- -----------------------------------------------------------------------------
create or replace function public._chef_sync_rec_ts(rec jsonb)
returns timestamptz
language sql
immutable
as $$
  select case
    when public._chef_sync_parse_ts(rec -> 'updatedAt') is not null
     and public._chef_sync_parse_ts(rec -> 'deletedAt') is not null
    then greatest(
           public._chef_sync_parse_ts(rec -> 'updatedAt'),
           public._chef_sync_parse_ts(rec -> 'deletedAt'))
    else coalesce(
           public._chef_sync_parse_ts(rec -> 'updatedAt'),
           public._chef_sync_parse_ts(rec -> 'deletedAt'))
  end;
$$;

-- -----------------------------------------------------------------------------
-- Признак tombstone: непустое поле `deletedAt` (аналог `_isDeletedJson`).
-- -----------------------------------------------------------------------------
create or replace function public._chef_sync_is_deleted(rec jsonb)
returns boolean
language sql
immutable
as $$
  select (rec ->> 'deletedAt') is not null
     and btrim(coalesce(rec ->> 'deletedAt', '')) <> '';
$$;

-- -----------------------------------------------------------------------------
-- LWW-решение: применить ли входящую запись (cand) поверх существующей (exist).
-- 1:1 с `DatabaseService._shouldApplyRemote` / `SyncService._isNewerEntry`:
--   * более новая метка побеждает;
--   * при равенстве меток tombstone приоритетнее живой записи;
--   * при отсутствии меток — tombstone побеждает живую запись, иначе не применять.
-- -----------------------------------------------------------------------------
create or replace function public._chef_sync_should_apply(
  cand_ts  timestamptz,
  cand_del boolean,
  exist_ts timestamptz,
  exist_del boolean
)
returns boolean
language sql
immutable
as $$
  select case
    when cand_ts is not null then
      case
        when exist_ts is null then true
        when cand_ts > exist_ts then true
        when cand_ts < exist_ts then false
        else (cand_del and not exist_del)
      end
    else
      case
        when exist_ts is not null then false
        else (cand_del and not exist_del)
      end
  end;
$$;

-- -----------------------------------------------------------------------------
-- Формат ISO-8601 UTC с миллисекундами (совпадает с форматом клиента
-- `DateTime.toIso8601String()`), для `cursor` и служебной метки `syncedAt`.
-- -----------------------------------------------------------------------------
create or replace function public._chef_sync_iso_utc(ts timestamptz)
returns text
language sql
immutable
as $$
  select to_char(ts at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"');
$$;


-- =============================================================================
-- RPC: атомарный LWW-merge дельты в существующий payload
-- =============================================================================
create or replace function public.chef_sync_merge(p_user_id uuid, p_delta jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_delta          jsonb;
  v_payload        jsonb;
  v_collections    text[] := array[
                      'products', 'recipes', 'orders',
                      'menu_templates', 'ingredient_aliases'];
  v_col            text;
  v_existing       jsonb;
  v_merged         jsonb;
  v_rec            jsonb;
  v_id             text;
  v_found          record;
  v_apply          boolean;
  v_applied        int := 0;
  v_new_ts         timestamptz;
  v_cursor         text;
  v_exist_settings jsonb;
  v_in_settings    jsonb;
  v_new_settings   jsonb;
  v_exist_ts       timestamptz;
  v_in_ts          timestamptz;
begin
  -- Дельта должна быть объектом (иначе — ошибка формата; Worker валидирует
  -- раньше, здесь — защитная проверка). NULL трактуем как пустую дельту.
  v_delta := coalesce(p_delta, '{}'::jsonb);
  if jsonb_typeof(v_delta) <> 'object' then
    raise exception 'invalid delta: expected json object'
      using errcode = '22023';
  end if;

  -- 1. Гарантируем строку и блокируем её — сериализует одновременные merge
  --    двух устройств в одной транзакции (закрывает окно гонки).
  insert into public.chef_sync_data (id, user_id, payload, updated_at)
  values (p_user_id::text, p_user_id, '{}'::jsonb, now())
  on conflict (user_id) do nothing;

  select payload into v_payload
  from public.chef_sync_data
  where user_id = p_user_id
  for update;

  v_payload := coalesce(v_payload, '{}'::jsonb);
  if jsonb_typeof(v_payload) <> 'object' then
    v_payload := '{}'::jsonb;
  end if;

  -- 2. Построчный LWW-merge каждой коллекции списков по `id`.
  foreach v_col in array v_collections loop
    v_existing := v_payload -> v_col;
    if v_existing is null or jsonb_typeof(v_existing) <> 'array' then
      v_existing := '[]'::jsonb;
    end if;
    v_merged := v_existing;

    if v_delta ? v_col and jsonb_typeof(v_delta -> v_col) = 'array' then
      for v_rec in select value from jsonb_array_elements(v_delta -> v_col) loop
        v_id := v_rec ->> 'id';
        if v_id is null or btrim(v_id) = '' then
          continue; -- id отсутствует/пустой — пропускаем
        end if;

        -- Ищем существующую запись с этим id в текущем массиве.
        select elem.ord - 1 as idx, elem.el as el
        into v_found
        from jsonb_array_elements(v_merged) with ordinality as elem(el, ord)
        where elem.el ->> 'id' = v_id
        limit 1;

        if not found then
          -- Нет записи — берём входящую (purge-защита остаётся на клиенте).
          v_merged := v_merged || jsonb_build_array(v_rec);
          v_applied := v_applied + 1;
        else
          v_apply := public._chef_sync_should_apply(
            public._chef_sync_rec_ts(v_rec),
            public._chef_sync_is_deleted(v_rec),
            public._chef_sync_rec_ts(v_found.el),
            public._chef_sync_is_deleted(v_found.el));
          if v_apply then
            v_merged := jsonb_set(
              v_merged, array[v_found.idx::text], v_rec, false);
            v_applied := v_applied + 1;
          end if;
        end if;
      end loop;
    end if;

    v_payload := jsonb_set(v_payload, array[v_col], v_merged, true);
  end loop;

  -- 3. settings — объект. Правило: входящие настройки применяются только если
  --    они СТРОГО новее по `updatedAt` (или существующих нет); при равенстве/
  --    отсутствии метки сохраняем существующее (консервативно, аналог
  --    `DatabaseService._mergeAllLocked`). `syncEnabled` из результата убираем
  --    всегда — это локальная настройка устройства, в облако не пишется.
  v_exist_settings := null;
  if v_payload ? 'settings' and jsonb_typeof(v_payload -> 'settings') = 'object' then
    v_exist_settings := v_payload -> 'settings';
  end if;

  v_in_settings := null;
  if v_delta ? 'settings' and jsonb_typeof(v_delta -> 'settings') = 'object' then
    v_in_settings := v_delta -> 'settings';
  end if;

  if v_in_settings is null then
    -- Входящих настроек нет — оставляем существующие, но нормализуем syncEnabled.
    v_new_settings := null;
    if v_exist_settings is not null then
      v_new_settings := v_exist_settings - 'syncEnabled';
    end if;
  elsif v_exist_settings is null then
    -- Существующих нет — берём входящие.
    v_new_settings := v_in_settings - 'syncEnabled';
    v_applied := v_applied + 1;
  else
    v_exist_ts := public._chef_sync_parse_ts(v_exist_settings -> 'updatedAt');
    v_in_ts    := public._chef_sync_parse_ts(v_in_settings -> 'updatedAt');
    if v_in_ts is null then
      v_new_settings := v_exist_settings;      -- входящие без метки — сохранить
    elsif v_exist_ts is null then
      v_new_settings := v_in_settings;         -- существующие без метки — принять
      v_applied := v_applied + 1;
    elsif v_in_ts > v_exist_ts then
      v_new_settings := v_in_settings;         -- входящие строго новее
      v_applied := v_applied + 1;
    else
      v_new_settings := v_exist_settings;      -- равенство/старше — сохранить
    end if;
    v_new_settings := v_new_settings - 'syncEnabled';
  end if;

  if v_new_settings is not null then
    v_payload := jsonb_set(v_payload, array['settings'], v_new_settings, true);
  end if;

  -- 4. Служебная метка syncedAt (ставится сервером, не мержится по LWW) и
  --    серверный курсор = новый updated_at.
  v_new_ts := clock_timestamp();
  v_cursor := public._chef_sync_iso_utc(v_new_ts);
  v_payload := jsonb_set(v_payload, array['syncedAt'], to_jsonb(v_cursor), true);

  update public.chef_sync_data
  set payload = v_payload, updated_at = v_new_ts
  where user_id = p_user_id;

  return jsonb_build_object(
    'payload', v_payload,
    'cursor',  v_cursor,
    'applied', v_applied);
end;
$$;

-- -----------------------------------------------------------------------------
-- A2. Права на RPC: исполнима только ролью service_role (Worker). Клиент
-- напрямую вызывать RPC не может; `p_user_id` приходит только от Worker-а с уже
-- проверенным JWT-`user_id` — доверять значению «из сети» нельзя.
-- -----------------------------------------------------------------------------
revoke execute on function public.chef_sync_merge(uuid, jsonb)
  from public, anon, authenticated;

grant execute on function public.chef_sync_merge(uuid, jsonb)
  to service_role;

-- Вспомогательные `_chef_sync_*` — чистые функции без доступа к данным,
-- их можно не ограничивать.

-- Проверка прав (выполнить после миграции):
--   select grantee, privilege_type
--   from information_schema.role_routine_grants
--   where routine_name = 'chef_sync_merge';
-- Ожидаем: только `service_role` (и владелец), не public/anon/authenticated.
