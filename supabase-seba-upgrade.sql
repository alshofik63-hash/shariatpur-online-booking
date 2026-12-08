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
