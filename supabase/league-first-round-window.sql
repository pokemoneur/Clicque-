-- First round starts immediately inside the selected local 12-hour window.
-- Apply after league-12h-schedule-fix.sql. Existing round records are preserved.
begin;
create or replace function public.clique_schedule_round_window()
returns trigger language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare p text; tz text; game_start timestamptz; local_now timestamp; anchor timestamp; local_open timestamp;
begin
 select round_start_period,round_timezone,starts_at into p,tz,game_start
 from public.clique_leagues where id=new.league_id;
 if game_start is null or tz is null then return new; end if;
 local_now:=game_start at time zone tz;
 anchor:=date_trunc('day',local_now)+case when p='noon' then interval '12 hours' else interval '0 hours' end;
 if local_now>=anchor and local_now<anchor+interval '12 hours' then
   local_open:=anchor;
 else
   if local_now>=anchor+interval '12 hours' then anchor:=anchor+interval '1 day'; end if;
   local_open:=anchor;
 end if;
 local_open:=local_open+make_interval(days=>new.round_no-1);
 new.opens_at:=case when new.round_no=1 and local_now>=local_open then game_start else local_open at time zone tz end;
 new.deadline:=(local_open+interval '12 hours') at time zone tz;
 return new;
end $$;

create or replace function public.clique_daily_vote_window()
returns trigger language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare p text; tz text; local_open timestamp; anchor timestamp;
begin
 if new.status in ('scheduled','open') then
  select round_start_period,round_timezone into p,tz from public.clique_leagues where id=new.league_id;
  if tz is null then new.deadline:=new.opens_at+interval '12 hours'; return new; end if;
  local_open:=new.opens_at at time zone tz;
  anchor:=date_trunc('day',local_open)+case when p='noon' then interval '12 hours' else interval '0 hours' end;
  if local_open>=anchor and local_open<anchor+interval '12 hours' then
    new.deadline:=(anchor+interval '12 hours') at time zone tz;
  else
    -- Preserve legacy windows when an existing round opens outside its selected period.
    new.deadline:=new.opens_at+interval '12 hours';
  end if;
 end if;
 return new;
end $$;
drop trigger if exists clique_schedule_round_window on public.clique_league_rounds;
create trigger clique_schedule_round_window before insert on public.clique_league_rounds for each row execute function public.clique_schedule_round_window();
drop trigger if exists clique_daily_vote_window on public.clique_league_rounds;
create trigger clique_daily_vote_window before insert or update of opens_at,status on public.clique_league_rounds for each row execute function public.clique_daily_vote_window();
-- Open previously scheduled first rounds when their selected window is now active.
-- Leave open/scored rounds and later rounds unchanged.
with eligible as (
 select r.id,l.round_timezone tz,l.round_start_period p,
 date_trunc('day',now() at time zone l.round_timezone)
 +case when l.round_start_period='noon' then interval '12 hours' else interval '0 hours' end as anchor,
 now() at time zone l.round_timezone as local_now
 from public.clique_league_rounds r join public.clique_leagues l on l.id=r.league_id
 where l.status='active' and r.status='scheduled' and r.round_no=1
)
update public.clique_league_rounds r set opens_at=now(),deadline=(e.anchor+interval '12 hours') at time zone e.tz
from eligible e where r.id=e.id and e.local_now>=e.anchor and e.local_now<e.anchor+interval '12 hours';
select public.clique_league_advance();
commit;
