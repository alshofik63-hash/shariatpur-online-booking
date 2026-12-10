-- SEBA driver application ↔ Supabase Auth repair
-- Run this once in Supabase Dashboard → SQL Editor for project gnyindizcexkuuralnby.
-- Safe to re-run: the column and index are created only when missing.

alter table public.driver_applications
  add column if not exists driver_user_id uuid
  references auth.users(id) on delete set null;

create index if not exists driver_applications_driver_user_id_idx
  on public.driver_applications(driver_user_id);

-- Older builds stored the Auth UUID in auth_link. Backfill only values
-- that are valid UUIDs; values such as 'MISSING' are deliberately ignored.
do $$
begin
  if exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'driver_applications'
      and column_name = 'auth_link'
  ) then
    execute $backfill$
      update public.driver_applications
      set driver_user_id = auth_link::text::uuid
      where driver_user_id is null
        and auth_link is not null
        and auth_link::text ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
    $backfill$;
  end if;
end $$;

-- The existing Admins can update driver applications policy should remain
-- in place. This migration does not weaken or replace any existing RLS policy.
