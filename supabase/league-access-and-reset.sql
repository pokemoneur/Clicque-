-- Clique League access controls, account-scoped reset, and selectable 12-hour rounds.
-- Run after leagues.sql, league-beta-test.sql, league-round-types.sql,
-- league-mode-duration.sql, and league-vote-timing.sql.
begin;

alter table public.clique_leagues add column if not exists round_start_period text not null default 'midnight'
  check (round_start_period in ('midnight','noon'));
alter table public.clique_leagues add column if not exists round_timezone text not null default 'UTC';

-- Reset only active/recruiting leagues connected to the developer account.
-- Hosted leagues are removed; entries in other people's leagues are removed only for this account.
do $$
declare developer_id uuid;
begin
 select id into developer_id from auth.users where lower(email)='charlesniagnebiz@gmail.com' limit 1;
 if developer_id is null then raise exception 'Developer account was not found; no league data was changed'; end if;
 delete from public.clique_leagues where host_id=developer_id and status in ('recruiting','active');
 delete from public.clique_league_decisions d using public.clique_league_rounds r,public.clique_league_members m
  where d.round_id=r.id and m.league_id=r.league_id and d.user_id=developer_id
    and m.user_id=developer_id and r.status in ('scheduled','open');
 delete from public.clique_league_members m using public.clique_leagues l
  where m.league_id=l.id and m.user_id=developer_id and l.status in ('recruiting','active');
 delete from public.clique_league_notifications n where n.user_id=developer_id
   and (n.league_id is null or not exists(select 1 from public.clique_league_members m where m.league_id=n.league_id and m.user_id=developer_id));
end $$;

create table if not exists public.clique_league_access (
  email text primary key check (email = lower(trim(email))),
  active boolean not null default true,
  granted_by uuid not null references auth.users(id),
  granted_at timestamptz not null default now()
);
alter table public.clique_league_access enable row level security;
revoke all on public.clique_league_access from public, anon, authenticated;

create or replace function public.clique_is_league_beta_user()
returns boolean language sql stable security definer set search_path=pg_catalog,public,auth,pg_temp as $$
 select public.clique_is_verified_account() and exists (
   select 1 from auth.users u
   where u.id=auth.uid() and lower(u.email)='charlesniagnebiz@gmail.com'
 ) or (public.clique_is_verified_account() and exists (
   select 1 from auth.users u join public.clique_league_access a on a.email=lower(u.email)
   where u.id=auth.uid() and a.active
 ));
$$;
revoke all on function public.clique_is_league_beta_user() from public,anon,authenticated;
grant execute on function public.clique_is_league_beta_user() to authenticated;

create or replace function public.clique_require_verified_account()
returns void language plpgsql stable security definer set search_path=pg_catalog,public,auth,pg_temp as $$
begin
 if not public.clique_is_verified_account() then
   raise exception 'Verified Clique account required. Sign up free, verify your email, and set a password.';
 end if;
 if not public.clique_is_league_beta_user() then
   raise exception 'Clique league feature coming soon';
 end if;
end $$;
revoke all on function public.clique_require_verified_account() from public,anon,authenticated;
grant execute on function public.clique_require_verified_account() to authenticated;

create or replace function public.clique_is_league_member(p_league uuid)
returns boolean language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
 select public.clique_is_league_beta_user() and exists(
   select 1 from public.clique_league_members where league_id=p_league and user_id=auth.uid()
 );
$$;
revoke all on function public.clique_is_league_member(uuid) from public,anon,authenticated;
grant execute on function public.clique_is_league_member(uuid) to authenticated;

create or replace function public.clique_league_wallet()
returns jsonb language sql security definer set search_path=pg_catalog,public,auth,pg_temp as $$
 select jsonb_build_object('beta',public.clique_is_league_beta_user(),
   'admin',exists(select 1 from auth.users u where u.id=auth.uid() and lower(u.email)='charlesniagnebiz@gmail.com'),
   'credits',coalesce((select balance from public.clique_credit_wallets where user_id=auth.uid()),0),
   'plus',false,'period_end',null)
 where public.clique_is_verified_account();
$$;
revoke all on function public.clique_league_wallet() from public,anon,authenticated;
grant execute on function public.clique_league_wallet() to authenticated;

create or replace function public.clique_league_public_list()
returns table(id uuid,title text,visibility text,duration_days integer,mode text,status text,max_players integer,recruit_deadline timestamptz,created_at timestamptz,player_count bigint,host_id uuid,invite_code text)
language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
 select l.id,l.title,l.visibility,l.duration_days,l.mode,l.status,l.max_players,l.recruit_deadline,l.created_at,
   (select count(*) from public.clique_league_members m where m.league_id=l.id and m.state='joined')+
   (select count(*) from public.clique_league_ai_members b where b.league_id=l.id and b.state='joined'),l.host_id,null::text
 from public.clique_leagues l where public.clique_is_league_beta_user()
   and l.visibility='public' and l.status='recruiting' and l.recruit_deadline>now()
 order by l.created_at desc limit 100;
$$;
revoke all on function public.clique_league_public_list() from public,anon,authenticated;
grant execute on function public.clique_league_public_list() to authenticated;

create or replace function public.clique_league_access_list()
returns table(email text,granted_at timestamptz)
language plpgsql stable security definer set search_path=pg_catalog,public,auth,pg_temp as $$
begin
 if not exists(select 1 from auth.users where id=auth.uid() and lower(email)='charlesniagnebiz@gmail.com') then
   raise exception 'Developer access required';
 end if;
 return query select a.email,a.granted_at from public.clique_league_access a where a.active order by a.email;
end $$;

create or replace function public.clique_league_access_set(p_email text,p_enabled boolean)
returns void language plpgsql security definer set search_path=pg_catalog,public,auth,pg_temp as $$
declare normalized text:=lower(trim(coalesce(p_email,'')));
begin
 if not exists(select 1 from auth.users where id=auth.uid() and lower(email)='charlesniagnebiz@gmail.com') then
   raise exception 'Developer access required';
 end if;
 if normalized !~ '^[a-z0-9._%+-]+@[a-z0-9.-]+[.][a-z]{2,}$' then raise exception 'Enter a valid email address'; end if;
 if not exists(select 1 from auth.users where lower(email)=normalized and is_anonymous=false and email_confirmed_at is not null) then
   raise exception 'No verified Clique account matches that email';
 end if;
 if p_enabled then
   insert into public.clique_league_access(email,active,granted_by,granted_at)
   values(normalized,true,auth.uid(),now())
   on conflict(email) do update set active=true,granted_by=auth.uid(),granted_at=now();
 else
   update public.clique_league_access set active=false where email=normalized;
 end if;
end $$;
revoke all on function public.clique_league_access_list() from public,anon,authenticated;
revoke all on function public.clique_league_access_set(text,boolean) from public,anon,authenticated;
grant execute on function public.clique_league_access_list(),public.clique_league_access_set(text,boolean) to authenticated;

create or replace function public.clique_league_schedule_set(p_league uuid,p_period text,p_timezone text)
returns void language plpgsql security definer set search_path=pg_catalog,public,auth,pg_temp as $$
begin
 perform public.clique_require_verified_account();
 if p_period not in ('midnight','noon') then raise exception 'Choose midnight-to-noon or noon-to-midnight'; end if;
 if not exists(select 1 from pg_catalog.pg_timezone_names where name=p_timezone) then raise exception 'Choose a recognized local time zone'; end if;
 update public.clique_leagues set round_start_period=p_period,round_timezone=p_timezone
  where id=p_league and host_id=auth.uid() and status='recruiting';
 if not found then raise exception 'Only the host can choose the schedule before the league starts'; end if;
end $$;
revoke all on function public.clique_league_schedule_set(uuid,text,text) from public,anon,authenticated;
grant execute on function public.clique_league_schedule_set(uuid,text,text) to authenticated;

create or replace function public.clique_schedule_round_window()
returns trigger language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare p text; tz text; game_start timestamptz; local_start timestamp; local_now timestamp;
begin
 select round_start_period,round_timezone,starts_at into p,tz,game_start
  from public.clique_leagues where id=new.league_id;
 if game_start is null or tz is null then return new; end if;
 local_start:=date_trunc('day',game_start at time zone tz)
   +case when p='noon' then interval '12 hours' else interval '0 hours' end;
 local_now:=game_start at time zone tz;
 if local_start<=local_now then local_start:=local_start+interval '1 day'; end if;
 local_start:=local_start+make_interval(days=>new.round_no-1);
 new.opens_at:=local_start at time zone tz;
 new.deadline:=new.opens_at+interval '12 hours';
 return new;
end $$;
drop trigger if exists clique_schedule_round_window on public.clique_league_rounds;
create trigger clique_schedule_round_window before insert on public.clique_league_rounds
 for each row execute function public.clique_schedule_round_window();

create or replace function public.clique_daily_vote_window()
returns trigger language plpgsql as $$
begin
 if new.status in ('scheduled','open') then new.deadline:=new.opens_at+interval '12 hours'; end if;
 return new;
end $$;
drop trigger if exists clique_daily_vote_window on public.clique_league_rounds;
create trigger clique_daily_vote_window before insert or update of opens_at,status on public.clique_league_rounds
 for each row execute function public.clique_daily_vote_window();
update public.clique_league_rounds set deadline=opens_at+interval '12 hours'
 where status in ('scheduled','open');

create or replace function public.clique_place_12h_vote_reminders()
returns trigger language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare parts text[]; round_deadline timestamptz; lead_time interval;
begin
 if new.kind<>'round_reminder' or new.dedupe_key is null or new.dedupe_key not like 'round:%' then return new; end if;
 parts:=string_to_array(new.dedupe_key,':');
 if cardinality(parts)<5 then return new; end if;
 lead_time:=case parts[5] when '1 hour' then interval '1 hour' when '30 minutes' then interval '30 minutes'
   when '15 minutes' then interval '15 minutes' when '5 minutes' then interval '5 minutes'
   when '1 minute' then interval '1 minute' else null end;
 if lead_time is null then return new; end if;
 select r.deadline into round_deadline from public.clique_league_rounds r
  where r.league_id=parts[2]::uuid and r.round_no=parts[3]::integer;
 if round_deadline is not null then new.due_at:=round_deadline-lead_time; end if;
 return new;
end $$;
drop trigger if exists clique_place_12h_vote_reminders on public.clique_league_notifications;
create trigger clique_place_12h_vote_reminders before insert on public.clique_league_notifications
 for each row execute function public.clique_place_12h_vote_reminders();

commit;

