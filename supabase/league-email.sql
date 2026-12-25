-- Apply after leagues.sql. Email is opt-in and disabled by default.
begin;
create table if not exists public.clique_email_preferences (
  user_id uuid primary key references auth.users(id) on delete cascade,
  enabled boolean not null default false,
  updated_at timestamptz not null default now()
);
alter table public.clique_email_preferences enable row level security;
revoke all on public.clique_email_preferences from public, anon, authenticated;
create or replace function public.clique_email_preference(p_enabled boolean default null)
returns boolean language plpgsql security definer set search_path = pg_catalog, public, auth as $$
declare u uuid := auth.uid(); result boolean;
begin
  if u is null or not exists(select 1 from auth.users where id=u and email_confirmed_at is not null and email is not null) then
    raise exception 'Verified account required';
  end if;
  if p_enabled is not null then
    insert into public.clique_email_preferences(user_id,enabled) values(u,p_enabled)
    on conflict(user_id) do update set enabled=excluded.enabled, updated_at=now();
  end if;
  select enabled into result from public.clique_email_preferences where user_id=u;
  return coalesce(result,false);
end $$;
revoke all on function public.clique_email_preference(boolean) from public, anon;
grant execute on function public.clique_email_preference(boolean) to authenticated;

create table if not exists public.clique_email_deliveries (
  notification_id bigint primary key references public.clique_league_notifications(id) on delete cascade,
  attempts integer not null default 0,
  state text not null default 'pending' check(state in ('pending','sending','sent','failed')),
  next_attempt timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.clique_email_deliveries enable row level security;
revoke all on public.clique_email_deliveries from public, anon, authenticated;
create or replace function public.clique_email_claim()
returns table(notification_id bigint, recipient text, body text)
language plpgsql security definer set search_path = pg_catalog, public, auth as $$
begin
  insert into public.clique_email_deliveries(notification_id)
  select n.id from public.clique_league_notifications n
  join public.clique_email_preferences p on p.user_id=n.user_id and p.enabled
  where n.due_at<=now() and n.due_at>p.updated_at
    and n.kind in ('started','round_open','round_reminder','league_complete','player_joined')
  on conflict do nothing;
  return query
  with selected as (
    select d.notification_id from public.clique_email_deliveries d
    join public.clique_league_notifications n on n.id=d.notification_id
    join public.clique_email_preferences p on p.user_id=n.user_id and p.enabled
    join auth.users u on u.id=n.user_id and u.email_confirmed_at is not null
    where d.state in ('pending','sending') and d.next_attempt<=now() and d.attempts<5
    order by n.due_at limit 20 for update of d skip locked
  ), claimed as (
    update public.clique_email_deliveries d set state='sending', attempts=d.attempts+1,
      next_attempt=now()+interval '10 minutes', updated_at=now()
    from selected s where d.notification_id=s.notification_id returning d.notification_id
  )
  select n.id,u.email::text,n.body from claimed c
  join public.clique_league_notifications n on n.id=c.notification_id
  join auth.users u on u.id=n.user_id;
end $$;
create or replace function public.clique_email_finish(p_id bigint,p_success boolean)
returns void language sql security definer set search_path = pg_catalog, public as $$
  update public.clique_email_deliveries set state=case when p_success then 'sent' when attempts>=5 then 'failed' else 'pending' end,
    next_attempt=now()+interval '10 minutes', updated_at=now()
  where notification_id=p_id and state='sending';
$$;
revoke all on function public.clique_email_claim(), public.clique_email_finish(bigint,boolean) from public, anon, authenticated;
grant execute on function public.clique_email_claim(), public.clique_email_finish(bigint,boolean) to service_role;
commit;