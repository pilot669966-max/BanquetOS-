-- Таблица привязанных устройств для worker-auth (BanquetOS).
-- Применить в Supabase SQL Editor до включения /auth/login на production.
-- Клиент не читает и не пишет таблицу напрямую: доступ только у service_role
-- (Cloudflare Worker). RLS включён, клиентских политик нет.

create table if not exists public.user_devices (
  user_id uuid not null references auth.users(id) on delete cascade,
  device_id text not null,
  device_name text,
  created_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  primary key (user_id, device_id)
);

alter table public.user_devices enable row level security;

-- Политик для anon/authenticated нет: таблица доступна только service_role.
revoke all on table public.user_devices from anon, authenticated;
grant select, insert, update, delete on table public.user_devices to service_role;

create index if not exists user_devices_user_id_idx on public.user_devices (user_id);

-- Проверка после применения:
-- select relrowsecurity from pg_class where oid = 'public.user_devices'::regclass; -- true
-- select count(*) from public.user_devices;
