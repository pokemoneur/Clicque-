-- Apply after leagues.sql and league-beta-test.sql.
-- Show participation without revealing other players' choices before scoring.
begin;
create or replace function public.clique_league_round_progress(p_league uuid)
returns table(round_id uuid,user_id uuid,completed boolean,automatic boolean,submitted_at timestamptz)
language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
 select r.id,m.user_id,d.user_id is not null,coalesce(d.is_automatic,false),d.submitted_at
 from public.clique_league_rounds r
 join public.clique_league_members m on m.league_id=r.league_id
 left join public.clique_league_decisions d on d.round_id=r.id and d.user_id=m.user_id
 where r.league_id=p_league and public.clique_is_verified_account() and public.clique_is_league_member(p_league)
 union all
 select r.id,b.id,d.ai_id is not null,false,d.submitted_at
 from public.clique_league_rounds r
 join public.clique_league_ai_members b on b.league_id=r.league_id
 left join public.clique_league_ai_decisions d on d.round_id=r.id and d.ai_id=b.id
 where r.league_id=p_league and public.clique_is_verified_account() and public.clique_is_league_member(p_league);
$$;
revoke all on function public.clique_league_round_progress(uuid) from public,anon,authenticated;
grant execute on function public.clique_league_round_progress(uuid) to authenticated;
commit;
