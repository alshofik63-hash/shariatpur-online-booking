-- SEBA: repair driver_locations schema for the current per-booking GPS app.
-- Safe for both cases: (1) the older per-driver table was created by seba-supabase-update.sql,
-- or (2) the current per-booking table already exists.
-- Existing old rows are preserved in driver_locations_legacy_20261208.

do $$
begin
  if to_regclass('public.driver_locations') is not null
     and not exists (
       select 1 from information_schema.columns
       where table_schema='public' and table_name='driver_locations'
         and column_name='booking_id'
     ) then
    if to_regclass('public.driver_locations_legacy_20261208') is not null then
      raise exception 'Backup table driver_locations_legacy_20261208 already exists. Stop and inspect before rerunning.';
    end if;
    alter table public.driver_locations rename to driver_locations_legacy_20261208;
  end if;
end $$;

create table if not exists public.driver_locations (
  booking_id text primary key,
  driver_user_id uuid not null references auth.users(id) on delete cascade,
  latitude double precision not null,
  longitude double precision not null,
  tracking_token text not null unique,
  is_active boolean not null default true,
  updated_at timestamptz not null default now()
);

alter table public.driver_locations
  add column if not exists booking_id text,
  add column if not exists driver_user_id uuid references auth.users(id) on delete cascade,
  add column if not exists latitude double precision,
  add column if not exists longitude double precision,
  add column if not exists tracking_token text,
  add column if not exists is_active boolean not null default true,
  add column if not exists updated_at timestamptz not null default now();

-- The current driver app uses upsert(..., {onConflict:'booking_id'}).
create unique index if not exists driver_locations_booking_id_uidx
  on public.driver_locations(booking_id);
create unique index if not exists driver_locations_tracking_token_uidx
  on public.driver_locations(tracking_token);

alter table public.driver_locations enable row level security;
grant select, insert, update on public.driver_locations to authenticated;

drop policy if exists "driver_locations_driver_select" on public.driver_locations;
create policy "driver_locations_driver_select"
  on public.driver_locations for select to authenticated
  using (driver_user_id = auth.uid());

drop policy if exists "driver_locations_driver_insert" on public.driver_locations;
create policy "driver_locations_driver_insert"
  on public.driver_locations for insert to authenticated
  with check (driver_user_id = auth.uid());

drop policy if exists "driver_locations_driver_update" on public.driver_locations;
create policy "driver_locations_driver_update"
  on public.driver_locations for update to authenticated
  using (driver_user_id = auth.uid())
  with check (driver_user_id = auth.uid());

drop policy if exists "driver_locations_admin_select" on public.driver_locations;
create policy "driver_locations_admin_select"
  on public.driver_locations for select to authenticated
  using (exists (
    select 1 from public.admin_users a where a.user_id = auth.uid()
  ));

create or replace function public.get_driver_location(p_token text)
returns table(latitude double precision, longitude double precision, updated_at timestamptz)
language sql
security definer
set search_path = public
as $$
  select dl.latitude, dl.longitude, dl.updated_at
  from public.driver_locations dl
  where dl.tracking_token = p_token
    and dl.is_active = true
  limit 1;
$$;

grant execute on function public.get_driver_location(text) to anon, authenticated;

-- Keep GPS changes available to any future realtime admin view.
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1 from pg_publication_tables
       where pubname='supabase_realtime' and schemaname='public'
         and tablename='driver_locations'
     ) then
    alter publication supabase_realtime add table public.driver_locations;
  end if;
end $$;
