-- Права доступа (entitlements) и лицензионные ключи BanquetOS (M1).
-- Применить в Supabase SQL Editor до деплоя Worker с /v1/entitlement.
-- Клиент не читает и не пишет эти таблицы напрямую: доступ только у service_role
-- (Cloudflare Worker). RLS включён, клиентских политик нет.
-- Выдача/продление/отзыв лицензий — вручную через SQL Editor / service role.

create extension if not exists pgcrypto;

-- Текущее право доступа пользователя (одна строка на пользователя).
create table if not exists public.user_entitlements (
  user_id uuid primary key references auth.users(id) on delete cascade,
  plan text not null check (plan in ('trial', 'start', 'chef', 'catering', 'unlimited')),
  source text not null default 'manual'
    check (source in ('trial', 'license', 'manual', 'promo')),
  expires_at timestamptz,
  max_devices integer not null default 1,
  ai_limit integer not null default 0,
  ai_used integer not null default 0,
  ai_period_start timestamptz not null default now(),
  revoked_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.user_entitlements enable row level security;
revoke all on table public.user_entitlements from anon, authenticated;
grant select, insert, update, delete on table public.user_entitlements to service_role;

-- Лицензионные ключи активации. Хранится только SHA-256 хеш ключа (hex).
create table if not exists public.license_keys (
  id uuid primary key default gen_random_uuid(),
  key_hash text not null unique,
  plan text not null check (plan in ('start', 'chef', 'catering', 'unlimited')),
  duration_days integer,
  expires_at timestamptz,
  bound_user_id uuid references auth.users(id) on delete set null,
  bound_device_id text,
  bound_at timestamptz,
  activated_expires_at timestamptz,
  revoked_at timestamptz,
  note text,
  created_at timestamptz not null default now()
);

alter table public.license_keys enable row level security;
revoke all on table public.license_keys from anon, authenticated;
grant select, insert, update, delete on table public.license_keys to service_role;

create index if not exists license_keys_bound_user_idx on public.license_keys (bound_user_id);

-- ---------- Администрирование (выполнять вручную в SQL Editor) ----------

-- 1) Выпустить новый ключ. OPEN ключ показывается один раз: сохраните его
--    и передайте клиенту. В БД попадает только хеш.
--    duration_days — срок после активации; expires_at — жёсткий дедлайн ключа
--    (можно не задавать). Для unlimited оба поля можно оставить null.
-- insert into public.license_keys (key_hash, plan, duration_days, note)
-- values (
--   encode(digest('BNQ-XXXX-XXXX-XXXX-XXXX', 'sha256'), 'hex'),
--   'chef',
--   365,
--   'ООО Ромашка, счёт №1'
-- );

-- 2) Выдать тариф вручную (без ключа) по email пользователя.
-- insert into public.user_entitlements
--   (user_id, plan, source, expires_at, max_devices, ai_limit, ai_used, ai_period_start)
-- select id, 'chef', 'manual', now() + interval '365 days', 3, 1000, 0, now()
-- from auth.users where email = 'client@example.com'
-- on conflict (user_id) do update set
--   plan = excluded.plan,
--   source = excluded.source,
--   expires_at = excluded.expires_at,
--   max_devices = excluded.max_devices,
--   ai_limit = excluded.ai_limit,
--   ai_used = 0,
--   ai_period_start = now(),
--   revoked_at = null,
--   updated_at = now();

-- 3) Продлить текущий тариф на месяц.
-- update public.user_entitlements
-- set expires_at = coalesce(expires_at, now()) + interval '30 days',
--     revoked_at = null,
--     updated_at = now()
-- where user_id = (select id from auth.users where email = 'client@example.com');

-- 4) Отозвать доступ (приложение получит active=false).
-- update public.user_entitlements
-- set revoked_at = now(), updated_at = now()
-- where user_id = (select id from auth.users where email = 'client@example.com');

-- 5) Отозвать неактивированный/утративший силу ключ.
-- update public.license_keys
-- set revoked_at = now()
-- where key_hash = encode(digest('BNQ-XXXX-XXXX-XXXX-XXXX', 'sha256'), 'hex');

-- Проверка после применения:
-- select relrowsecurity from pg_class
--  where oid in ('public.user_entitlements'::regclass, 'public.license_keys'::regclass);
-- Ожидается: true, true.
