-- SEBA app upgrade migration
-- Run once in Supabase SQL Editor for project gnyindizcexkuuralnby.
alter table public.driver_applications
  add column if not exists photo_url text,
  add column if not exists availability_status text not null default 'free';

create table if not exists public.customer_reports (
  id uuid primary key default gen_random_uuid(),
  customer_name text,
  phone text,
  booking_id text,
  report_type text not null default 'অন্যান্য',
  message text not null,
  status text not null default 'new',
  created_at timestamptz not null default now()
);

alter table public.customer_reports enable row level security;
drop policy if exists "customer_reports_public_insert" on public.customer_reports;
create policy "customer_reports_public_insert"
  on public.customer_reports for insert to anon, authenticated
  with check (true);
drop policy if exists "customer_reports_admin_select" on public.customer_reports;
create policy "customer_reports_admin_select"
  on public.customer_reports for select to authenticated
  using (exists (select 1 from public.admin_users a where a.user_id = auth.uid()));
drop policy if exists "customer_reports_admin_update" on public.customer_reports;
create policy "customer_reports_admin_update"
  on public.customer_reports for update to authenticated
  using (exists (select 1 from public.admin_users a where a.user_id = auth.uid()))
  with check (exists (select 1 from public.admin_users a where a.user_id = auth.uid()));

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('driver-photos', 'driver-photos', true, 5242880, array['image/jpeg','image/png','image/webp'])
on conflict (id) do update set public=true, file_size_limit=5242880,
  allowed_mime_types=array['image/jpeg','image/png','image/webp'];

drop policy if exists "driver_photos_public_read" on storage.objects;
create policy "driver_photos_public_read"
  on storage.objects for select to anon, authenticated
  using (bucket_id = 'driver-photos');
drop policy if exists "driver_photos_pending_upload" on storage.objects;
create policy "driver_photos_pending_upload"
  on storage.objects for insert to anon, authenticated
  with check (bucket_id = 'driver-photos' and (storage.foldername(name))[1] = 'pending');

-- Keep each driver's availability correct even when several bookings run at once.
create or replace function public.sync_seba_driver_availability()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  old_driver uuid;
  new_driver uuid;
begin
  if tg_op = 'DELETE' then
    old_driver := old.driver_user_id;
  else
    new_driver := new.driver_user_id;
    if tg_op = 'UPDATE' then
      old_driver := old.driver_user_id;
    end if;
  end if;

  if old_driver is not null and old_driver is distinct from new_driver then
    update public.driver_applications da
      set availability_status = case when exists (
        select 1 from public.bookings b
        where b.driver_user_id = old_driver
          and b.status in ('নিশ্চিত','চলমান')
      ) then 'busy' else 'free' end
    where da.driver_user_id = old_driver;
  end if;

  if new_driver is not null then
    update public.driver_applications da
      set availability_status = case when exists (
        select 1 from public.bookings b
        where b.driver_user_id = new_driver
          and b.status in ('নিশ্চিত','চলমান')
      ) then 'busy' else 'free' end
    where da.driver_user_id = new_driver;
  end if;

  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;

drop trigger if exists seba_driver_availability_sync on public.bookings;
create trigger seba_driver_availability_sync
after insert or update of driver_user_id, status or delete
on public.bookings
for each row execute function public.sync_seba_driver_availability();

-- Live driver location table (the driver app updates this while a trip is active).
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
  add column if not exists tracking_token text,
  add column if not exists is_active boolean not null default true,
  add column if not exists updated_at timestamptz not null default now();
create unique index if not exists driver_locations_tracking_token_uidx
  on public.driver_locations(tracking_token);

alter table public.driver_locations enable row level security;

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
  using (exists (select 1 from public.admin_users a where a.user_id = auth.uid()));

-- Public tracking endpoint: a random token exposes only the active coordinates.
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


-- ============================================================
-- DRIVER TRACKING SCHEMA REPAIR (per-booking GPS)
-- ============================================================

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
