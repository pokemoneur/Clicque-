-- Restrict online room documents to their room members and keep private room
-- codes out of the public room listing/preview RPCs.
-- Apply after schema.sql and the existing clicque_room_* RPCs are installed.
begin;

create or replace function public.clicque_room_is_member(p_code text)
returns boolean
language sql stable security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
  select auth.uid() is not null
    and p_code ~ '^[A-Z0-9]{5}$'
    and exists (
      select 1 from public.docs d
      where d.parent = 'rooms/' || p_code || '/members'
        and d.id = auth.uid()::text
    );
$$;
revoke all on function public.clicque_room_is_member(text) from public, anon;
grant execute on function public.clicque_room_is_member(text) to authenticated;

create or replace function public.clicque_room_list()
returns jsonb
language sql stable security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
  select coalesce(jsonb_agg(
    jsonb_build_object(
      'id', r.id,
      'name', coalesce(r.data->'name', '"Room"'::jsonb),
      'n', coalesce(r.data->'n', '7'::jsonb),
      'chat', coalesce(r.data->'chat', '90'::jsonb),
      'priv', coalesce(r.data->'priv', 'false'::jsonb),
      'voice', coalesce(r.data->'voice', 'false'::jsonb),
      'status', r.data->'status',
      'cnt', coalesce(r.data->'cnt', '1'::jsonb),
      'ts', r.data->'ts'
    ) order by r.ts desc
  ), '[]'::jsonb)
  from (
    select d.id, d.data, d.ts
    from public.docs d
    where auth.uid() is not null
      and d.parent = 'rooms'
      and d.data->>'status' = 'lobby'
      and d.ts > (extract(epoch from now()) * 1000)::bigint - 1800000
    order by d.ts desc
    limit 200
  ) r
$$;
revoke all on function public.clicque_room_list() from public, anon;
grant execute on function public.clicque_room_list() to authenticated;

create or replace function public.clicque_room_preview(p_code text)
returns jsonb
language sql stable security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
  select jsonb_build_object(
    'id', d.id,
    'name', coalesce(d.data->'name', '"Room"'::jsonb),
    'n', coalesce(d.data->'n', '7'::jsonb),
    'chat', coalesce(d.data->'chat', '90'::jsonb),
    'priv', coalesce(d.data->'priv', 'false'::jsonb),
    'voice', coalesce(d.data->'voice', 'false'::jsonb),
    'host', d.data->'host',
    'status', d.data->'status',
    'cnt', coalesce(d.data->'cnt', '1'::jsonb),
    'ts', d.data->'ts'
  )
  from public.docs d
  where auth.uid() is not null
    and p_code ~ '^[A-Z0-9]{5}$'
    and d.parent = 'rooms'
    and d.id = p_code
    and (
      d.data->>'status' = 'lobby'
      or d.owner = auth.uid()
      or public.clicque_room_is_member(p_code)
    )
  limit 1;
$$;
revoke all on function public.clicque_room_preview(text) from public, anon;
grant execute on function public.clicque_room_preview(text) to authenticated;

drop policy if exists "docs read" on public.docs;
drop policy if exists "docs read own" on public.docs;
drop policy if exists "docs room members read" on public.docs;
create policy "docs room members read" on public.docs
  for select to authenticated using (
    owner = auth.uid()
    or (
      parent = 'rooms'
      and id ~ '^[A-Z0-9]{5}$'
      and public.clicque_room_is_member(id)
    )
    or (
      parent ~ '^rooms/[A-Z0-9]{5}(/.*)?$'
      and public.clicque_room_is_member(split_part(parent, '/', 2))
    )
  );

drop policy if exists "docs insert" on public.docs;
drop policy if exists "docs insert own room" on public.docs;
create policy "docs insert own room" on public.docs
  for insert to authenticated with check (
    owner = auth.uid()
    and (
      (
        parent = 'rooms'
        and id ~ '^[A-Z0-9]{5}$'
        and data->>'host' = auth.uid()::text
        and data->>'status' = 'lobby'
      )
      or (
        parent ~ '^rooms/[A-Z0-9]{5}/.+$'
        and parent <> ('rooms/' || split_part(parent, '/', 2) || '/members')
        and public.clicque_room_is_member(split_part(parent, '/', 2))
      )
    )
  );

commit;

