-- Use one membership-safe RPC for the Current Leagues view.
-- Run after supabase/leagues.sql (and league-beta-test.sql when enabled).
create or replace function public.clique_league_my_list()
returns table(
 id uuid,title text,visibility text,duration_days integer,mode text,status text,
 max_players integer,recruit_deadline timestamptz,created_at timestamptz,
 player_count bigint,host_id uuid,invite_code text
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
             then l.invite_code else null::text end
 from public.clique_leagues l
 where public.clique_is_verified_account()
   and exists(select 1 from public.clique_league_members m
              where m.league_id=l.id and m.user_id=auth.uid())
 order by l.created_at desc
 limit 100;
$$;

revoke all on function public.clique_league_my_list() from public,anon,authenticated;
grant execute on function public.clique_league_my_list() to authenticated;
