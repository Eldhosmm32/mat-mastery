-- Shop catalog and per-student gift assignments.
-- This expects the existing public.profiles table, with UUID id,
-- username, secret_code, and boolean status columns.

create table if not exists public.shop_items (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(trim(name)) > 0),
  description text not null default '',
  cost integer not null check (cost >= 0),
  value text not null default '',
  category text not null default 'Gifts',
  image_url text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.student_shop_assignments (
  student_id uuid not null references public.profiles(id) on delete cascade,
  shop_item_id uuid not null references public.shop_items(id) on delete cascade,
  assigned_at timestamptz not null default now(),
  primary key (student_id, shop_item_id)
);

create index if not exists student_shop_assignments_student_id_idx
  on public.student_shop_assignments (student_id);

alter table public.shop_items enable row level security;
alter table public.student_shop_assignments enable row level security;

-- Students read gifts only through the credential-checked function below.
-- Manage catalog and assignments from the Supabase dashboard/Table Editor.
revoke all on public.shop_items from anon, authenticated;
revoke all on public.student_shop_assignments from anon, authenticated;

create or replace function public.get_student_shop_items(
  p_student_id uuid,
  p_secret_code text
)
returns table (
  id uuid,
  name text,
  description text,
  cost integer,
  value text,
  category text,
  image_url text
)
language sql
security definer
set search_path = public, pg_temp
as $$
  select
    item.id,
    item.name,
    item.description,
    item.cost,
    item.value,
    item.category,
    item.image_url
  from public.shop_items as item
  join public.student_shop_assignments as assignment
    on assignment.shop_item_id = item.id
  where assignment.student_id = p_student_id
    and item.is_active
    and exists (
      select 1
      from public.profiles as profile
      where profile.id = p_student_id
        and profile.secret_code = p_secret_code
        and profile.status = true
    )
  order by item.category, item.name;
$$;

revoke all on function public.get_student_shop_items(uuid, text) from public;
grant execute on function public.get_student_shop_items(uuid, text)
  to anon, authenticated;

create table if not exists public.student_app_state (
  student_id uuid primary key references public.profiles(id) on delete cascade,
  journey jsonb not null default '{}'::jsonb,
  last_key text not null default '',
  updated_at timestamptz not null default now()
);

alter table public.student_app_state enable row level security;
revoke all on public.student_app_state from anon, authenticated;

create or replace function public.get_student_app_state(
  p_student_id uuid,
  p_secret_code text
)
returns jsonb
language sql
security definer
set search_path = public, pg_temp
as $$
  select jsonb_build_object(
    'journey', coalesce(app_state.journey, '{}'::jsonb),
    'last_key', coalesce(app_state.last_key, '')
  )
  from public.profiles as profile
  left join public.student_app_state as app_state
    on app_state.student_id = profile.id
  where profile.id = p_student_id
    and profile.secret_code = p_secret_code
    and profile.status = true;
$$;

create or replace function public.save_student_app_state(
  p_student_id uuid,
  p_secret_code text,
  p_journey jsonb,
  p_last_key text
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if not exists (
    select 1
    from public.profiles as profile
    where profile.id = p_student_id
      and profile.secret_code = p_secret_code
      and profile.status = true
  ) then
    return false;
  end if;

  insert into public.student_app_state (student_id, journey, last_key, updated_at)
  values (
    p_student_id,
    case when jsonb_typeof(p_journey) = 'object' then p_journey else '{}'::jsonb end,
    coalesce(p_last_key, ''),
    now()
  )
  on conflict (student_id) do update
  set journey = excluded.journey,
      last_key = excluded.last_key,
      updated_at = now();

  return true;
end;
$$;

revoke all on function public.get_student_app_state(uuid, text) from public;
grant execute on function public.get_student_app_state(uuid, text)
  to anon, authenticated;

revoke all on function public.save_student_app_state(uuid, text, jsonb, text)
  from public;
grant execute on function public.save_student_app_state(uuid, text, jsonb, text)
  to anon, authenticated;
