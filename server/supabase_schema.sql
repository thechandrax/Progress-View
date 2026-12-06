-- Run this SQL inside Supabase SQL Editor (Free Tier) to enable multi-device cloud sync & alert logs

create table if not exists public.user_sync_state (
  device_id text primary key,
  fcm_token text,
  bg_monitor_enabled boolean not null default true,
  market_hours_only boolean not null default true,
  zero_fake_guard_enabled boolean not null default true,
  alerts jsonb not null default '[]'::jsonb,
  groups jsonb not null default '[]'::jsonb,
  backup_snapshot jsonb,
  updated_at timestamptz not null default now()
);

create table if not exists public.alert_history (
  id text primary key,
  device_id text not null references public.user_sync_state(device_id) on delete cascade,
  alert_id text,
  symbol text not null,
  title text not null,
  message text not null,
  timeframe text,
  triggered_value double precision,
  triggered_at text,
  source text default 'Central Server',
  created_at timestamptz not null default now()
);

create index if not exists idx_alert_history_device on public.alert_history(device_id, created_at desc);

alter table public.user_sync_state enable row level security;
alter table public.alert_history enable row level security;

grant usage on schema public to service_role;
grant select, insert, update, delete on table public.user_sync_state to service_role;
grant select, insert, update, delete on table public.alert_history to service_role;
