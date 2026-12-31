-- Preserve standings at round opening and scoring. Existing rounds have no historical baseline.
begin;
create table if not exists public.clique_round_standing_snapshots (
 round_id uuid primary key references public.clique_league_rounds(id) on delete cascade,
 before_rows jsonb not null, after_rows jsonb
);
alter table public.clique_round_standing_snapshots enable row level security;
revoke all on public.clique_round_standing_snapshots from public,anon,authenticated;
create or replace function public.clique_capture_standings(p_league uuid)
returns jsonb language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
 select coalesce(jsonb_agg(to_jsonb(s) order by s.rank),'[]'::jsonb) from (
  select id,display_name,score,state,row_number() over(order by case state when 'joined' then 0 when 'completed' then 0 else 1 end,
   case when state='eliminated' then placement end asc nulls last,score desc,joined_at,id) as rank
  from (
   select user_id id,display_name,score,state,placement,joined_at from public.clique_league_members where league_id=p_league and state<>'forfeited'
   union all select id,display_name,score,state,placement,joined_at from public.clique_league_ai_members where league_id=p_league and state<>'forfeited'
  ) p
 ) s
$$;
create or replace function public.clique_snapshot_round()
returns trigger language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
begin
 if new.status='open' and (tg_op='INSERT' or old.status is distinct from new.status) then
  insert into public.clique_round_standing_snapshots(round_id,before_rows)
  values(new.id,public.clique_capture_standings(new.league_id)) on conflict do nothing;
 elsif tg_op='UPDATE' and new.status='scored' and old.status is distinct from new.status then
  update public.clique_round_standing_snapshots set after_rows=public.clique_capture_standings(new.league_id) where round_id=new.id;
 end if;
 return new;
end $$;
drop trigger if exists clique_snapshot_round on public.clique_league_rounds;
create trigger clique_snapshot_round after insert or update of status on public.clique_league_rounds
for each row execute function public.clique_snapshot_round();
create or replace function public.clique_league_standing_changes(p_round uuid)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public,pg_temp as $$
declare data jsonb;
begin
 if not public.clique_is_verified_account() or not exists(
  select 1 from public.clique_league_rounds r join public.clique_league_members m on m.league_id=r.league_id
  where r.id=p_round and m.user_id=auth.uid()
 ) then raise exception 'League membership required'; end if;
 select jsonb_build_object('before',s.before_rows,'after',s.after_rows) into data
 from public.clique_round_standing_snapshots s join public.clique_league_rounds r on r.id=s.round_id
 where s.round_id=p_round and r.status='scored' and s.after_rows is not null;
 return data;
end $$;
revoke all on function public.clique_capture_standings(uuid),public.clique_snapshot_round(),public.clique_league_standing_changes(uuid) from public,anon,authenticated;
grant execute on function public.clique_league_standing_changes(uuid) to authenticated;
commit;
