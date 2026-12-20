-- Keep every league in a player's history, including after forfeiting.
-- Run after supabase/leagues.sql (and league-beta-test.sql when enabled).
-- The membership row is separate from the league; forfeiting must not delete
-- the player's history. Keep completed and forfeited entries in Current Leagues.
drop function if exists public.clique_league_my_list();
create or replace function public.clique_league_my_list()
returns table(
 id uuid,title text,visibility text,duration_days integer,mode text,status text,
 max_players integer,recruit_deadline timestamptz,created_at timestamptz,
 player_count bigint,host_id uuid,invite_code text,current_round integer,my_state text
)
language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
 select l.id,l.title,l.visibility,l.duration_days,l.mode,l.status,l.max_players,
        l.recruit_deadline,l.created_at,
        (select count(*) from public.clique_league_members m
         where m.league_id=l.id and m.state='joined')
        +(select count(*) from public.clique_league_ai_members a
          where a.league_id=l.id and a.state='joined'),
        l.host_id,
        case when l.host_id=auth.uid() and l.visibility='private'
             then l.invite_code else null::text end,
        l.current_round,mine.state
 from public.clique_leagues l
 join public.clique_league_members mine on mine.league_id=l.id and mine.user_id=auth.uid()
 where public.clique_is_verified_account()
 order by l.created_at desc
 limit 100;
$$;

revoke all on function public.clique_league_my_list() from public,anon,authenticated;
grant execute on function public.clique_league_my_list() to authenticated;
