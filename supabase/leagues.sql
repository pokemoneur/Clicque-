-- Clique Plus leagues: isolated tables, member-only data, and server-side billing gates.
-- Apply once in Supabase SQL Editor. Stripe checkout/webhook functions provide paid entitlements.
begin;

create table if not exists public.clique_account_age_attestations (
  user_id uuid primary key references auth.users(id) on delete cascade,
  age_confirmed_at timestamptz not null default now()
);
alter table public.clique_account_age_attestations enable row level security;
revoke all on public.clique_account_age_attestations from public,anon,authenticated;

create or replace function public.clique_confirm_age()
returns void language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
begin
 if auth.uid() is null then raise exception 'Sign in required'; end if;
 insert into public.clique_account_age_attestations(user_id) values(auth.uid()) on conflict(user_id) do nothing;
end $$;
revoke all on function public.clique_confirm_age() from public,anon;
grant execute on function public.clique_confirm_age() to authenticated;

create or replace function public.clique_is_age_confirmed()
returns boolean language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
 select exists(select 1 from public.clique_account_age_attestations where user_id=auth.uid());
$$;
revoke all on function public.clique_is_age_confirmed() from public,anon;
grant execute on function public.clique_is_age_confirmed() to authenticated;

create or replace function public.clique_is_password_set()
returns boolean language sql stable security definer set search_path=pg_catalog,auth,pg_temp as $$
 select exists(select 1 from auth.users where id=auth.uid() and encrypted_password is not null);
$$;
revoke all on function public.clique_is_password_set() from public,anon;
grant execute on function public.clique_is_password_set() to authenticated;

create table if not exists public.clique_plus_subscriptions (
  user_id uuid primary key references auth.users(id) on delete cascade,
  stripe_customer_id text unique,
  stripe_subscription_id text unique,
  status text not null default 'inactive' check(status in ('active','inactive','past_due','canceled')),
  current_period_end timestamptz,
  updated_at timestamptz not null default now()
);
create table if not exists public.clique_credit_wallets (
  user_id uuid primary key references auth.users(id) on delete cascade,
  balance integer not null default 0 check(balance>=0), updated_at timestamptz not null default now()
);
create table if not exists public.clique_credit_ledger (
  id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
  delta integer not null, reason text not null, reference text unique, created_at timestamptz not null default now()
);
create table if not exists public.clique_credit_pending (
  session_id text primary key default ('pending:'||gen_random_uuid()::text), user_id uuid not null references auth.users(id) on delete cascade,
  credits integer not null check(credits in (1,5,10)), created_at timestamptz not null default now()
);
create table if not exists public.clique_plus_pending (
  user_id uuid primary key references auth.users(id) on delete cascade,
  session_id text unique, created_at timestamptz not null default now()
);
create table if not exists public.clique_leagues (
  id uuid primary key default gen_random_uuid(), host_id uuid not null references auth.users(id),
  title text not null check(length(title) between 2 and 48), visibility text not null check(visibility in ('private','public')),
  duration_days integer not null check(duration_days in (7,14,30)), mode text not null check(mode in ('cutthroat','points')),
  status text not null default 'recruiting' check(status in ('recruiting','active','completed','canceled')),
  max_players integer not null default 10 check(max_players between 2 and 10), invite_code text not null default replace(gen_random_uuid()::text,'-',''),
  recruit_deadline timestamptz not null default now()+interval '1 hour', starts_at timestamptz, ends_at timestamptz,
  current_round integer not null default 0, created_at timestamptz not null default now()
);
create table if not exists public.clique_league_members (
  league_id uuid not null references public.clique_leagues(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade, display_name text not null, avatar text not null default '😎',
  state text not null default 'joined' check(state in ('joined','forfeited','eliminated','completed')),
  score integer not null default 0, placement integer, joined_at timestamptz not null default now(),
  primary key(league_id,user_id)
);
create table if not exists public.clique_league_rounds (
  id uuid primary key default gen_random_uuid(), league_id uuid not null references public.clique_leagues(id) on delete cascade,
  round_no integer not null, opens_at timestamptz not null, deadline timestamptz not null, status text not null default 'scheduled' check(status in ('scheduled','open','scored')),
  result jsonb not null default '{}'::jsonb, current_open boolean not null default false, unique(league_id,round_no)
);
create table if not exists public.clique_league_decisions (
  round_id uuid not null references public.clique_league_rounds(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade, target_user_id uuid not null references auth.users(id),
  decision text not null check(decision in ('support','eliminate')), is_automatic boolean not null default false, submitted_at timestamptz not null default now(),
  primary key(round_id,user_id)
);
alter table public.clique_league_decisions add column if not exists is_automatic boolean not null default false;
alter table public.clique_league_rounds add column if not exists current_open boolean not null default false;
create table if not exists public.clique_league_chat (
  id bigint generated always as identity primary key, league_id uuid not null references public.clique_leagues(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade, display_name text not null, body text not null check(length(body) between 1 and 500), created_at timestamptz not null default now()
);
create table if not exists public.clique_league_log (
  id bigint generated always as identity primary key, league_id uuid not null references public.clique_leagues(id) on delete cascade,
  body text not null, created_at timestamptz not null default now()
);
create table if not exists public.clique_league_notifications (
  id bigint generated always as identity primary key, user_id uuid not null references auth.users(id) on delete cascade,
  league_id uuid references public.clique_leagues(id) on delete cascade, kind text not null, body text not null,
  due_at timestamptz not null default now(), delivered_at timestamptz, read_at timestamptz, dedupe_key text
);
drop index if exists public.clique_notice_dedupe_idx;
create unique index if not exists clique_notice_dedupe_idx on public.clique_league_notifications(dedupe_key);
create table if not exists public.clique_stripe_events (
  event_id text primary key, received_at timestamptz not null default now()
);

create index if not exists clique_leagues_open_idx on public.clique_leagues(status,visibility,recruit_deadline);
create index if not exists clique_members_user_idx on public.clique_league_members(user_id,state);
create index if not exists clique_round_due_idx on public.clique_league_rounds(status,deadline);
create index if not exists clique_chat_idx on public.clique_league_chat(league_id,created_at);
create index if not exists clique_notice_idx on public.clique_league_notifications(user_id,read_at,due_at);

alter table public.clique_plus_subscriptions enable row level security;
alter table public.clique_credit_wallets enable row level security;
alter table public.clique_credit_ledger enable row level security;
alter table public.clique_credit_pending enable row level security;
alter table public.clique_plus_pending enable row level security;
alter table public.clique_leagues enable row level security;
alter table public.clique_league_members enable row level security;
alter table public.clique_league_rounds enable row level security;
alter table public.clique_league_decisions enable row level security;
alter table public.clique_league_chat enable row level security;
alter table public.clique_league_log enable row level security;
alter table public.clique_league_notifications enable row level security;
alter table public.clique_stripe_events enable row level security;

create or replace function public.clique_is_verified_account()
returns boolean language sql stable security definer set search_path=pg_catalog,public,auth,pg_temp as $$
 select exists(select 1 from auth.users u where u.id=auth.uid() and u.is_anonymous=false and u.email_confirmed_at is not null and u.encrypted_password is not null) and public.clique_is_age_confirmed();
$$;
revoke all on function public.clique_is_verified_account() from public,anon;
grant execute on function public.clique_is_verified_account() to authenticated;

create or replace function public.clique_require_verified_account()
returns void language plpgsql stable security definer set search_path=pg_catalog,public,auth,pg_temp as $$
begin
 if not public.clique_is_verified_account() then raise exception 'Verified Clique account required. Sign up free, verify your email, and set a password.'; end if;
end $$;
revoke all on function public.clique_require_verified_account() from public,anon,authenticated;
grant execute on function public.clique_require_verified_account() to authenticated;

create or replace function public.clique_is_league_member(p_league uuid)
returns boolean language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
 select public.clique_is_verified_account() and exists(select 1 from public.clique_league_members where league_id=p_league and user_id=auth.uid());
$$;
revoke all on function public.clique_is_league_member(uuid) from public,anon,authenticated;
grant execute on function public.clique_is_league_member(uuid) to authenticated;

drop policy if exists clique_own_subscription on public.clique_plus_subscriptions;
create policy clique_own_subscription on public.clique_plus_subscriptions for select to authenticated using(user_id=auth.uid());
drop policy if exists clique_own_wallet on public.clique_credit_wallets;
create policy clique_own_wallet on public.clique_credit_wallets for select to authenticated using(user_id=auth.uid());
drop policy if exists clique_own_ledger on public.clique_credit_ledger;
create policy clique_own_ledger on public.clique_credit_ledger for select to authenticated using(user_id=auth.uid());
drop policy if exists clique_league_view on public.clique_leagues;
create policy clique_league_view on public.clique_leagues for select to authenticated using(
  (visibility='public' and status='recruiting') or host_id=auth.uid() or public.clique_is_league_member(id)
);
drop policy if exists clique_member_view on public.clique_league_members;
create policy clique_member_view on public.clique_league_members for select to authenticated using(public.clique_is_league_member(league_id));
drop policy if exists clique_round_view on public.clique_league_rounds;
create policy clique_round_view on public.clique_league_rounds for select to authenticated using(public.clique_is_league_member(league_id));
drop policy if exists clique_decision_view on public.clique_league_decisions;
create policy clique_decision_view on public.clique_league_decisions for select to authenticated using(user_id=auth.uid() or exists(select 1 from public.clique_league_rounds r where r.id=round_id and r.status='scored' and public.clique_is_league_member(r.league_id)));
drop policy if exists clique_chat_view on public.clique_league_chat;
create policy clique_chat_view on public.clique_league_chat for select to authenticated using(public.clique_is_league_member(league_id));
drop policy if exists clique_log_view on public.clique_league_log;
create policy clique_log_view on public.clique_league_log for select to authenticated using(public.clique_is_league_member(league_id));
drop policy if exists clique_notice_view on public.clique_league_notifications;
create policy clique_notice_view on public.clique_league_notifications for select to authenticated using(user_id=auth.uid());
drop policy if exists clique_notice_read on public.clique_league_notifications;
create policy clique_notice_read on public.clique_league_notifications for update to authenticated using(user_id=auth.uid()) with check(user_id=auth.uid());
revoke all on table public.clique_plus_subscriptions,public.clique_credit_wallets,public.clique_credit_ledger,public.clique_credit_pending,public.clique_plus_pending,public.clique_leagues,public.clique_league_members,public.clique_league_rounds,public.clique_league_decisions,public.clique_league_chat,public.clique_league_log,public.clique_league_notifications,public.clique_stripe_events from public,anon,authenticated;
grant select on table public.clique_plus_subscriptions,public.clique_credit_wallets,public.clique_credit_ledger,public.clique_leagues,public.clique_league_members,public.clique_league_rounds,public.clique_league_decisions,public.clique_league_chat,public.clique_league_log to authenticated;
-- League metadata (especially private invite codes) is exposed only through checked RPCs.
revoke select on table public.clique_leagues from authenticated;

create or replace function public.clique_league_create(p_title text,p_visibility text,p_days integer,p_mode text,p_limit integer,p_name text,p_avatar text,p_pay_with_credits boolean default true)
returns uuid language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare u uuid:=auth.uid(); l uuid; active_count integer; sub_ok boolean; w integer;
begin
 perform public.clique_require_verified_account();
 if u is null then raise exception 'Sign in required'; end if;
 perform pg_advisory_xact_lock(hashtextextended(u::text,0));
 if p_title is null or length(trim(p_title))<2 or p_name is null or length(trim(p_name))<1 then raise exception 'League name and player name are required'; end if;
 if p_days not in (7,14,30) or p_mode not in ('cutthroat','points') or p_visibility not in ('private','public') or p_limit not between 2 and 10 then raise exception 'Invalid league settings'; end if;
 select status='active' and current_period_end>now() into sub_ok from clique_plus_subscriptions where user_id=u;
 select count(*) into active_count from clique_league_members m join clique_leagues x on x.id=m.league_id where m.user_id=u and m.state='joined' and x.status in ('recruiting','active');
 if active_count>=10 then raise exception 'A player may have up to 10 active leagues'; end if;
 insert into clique_leagues(host_id,title,visibility,duration_days,mode,max_players) values(u,left(trim(p_title),48),p_visibility,p_days,p_mode,p_limit) returning id into l;
 if not coalesce(sub_ok,false) or p_pay_with_credits then
   select balance into w from clique_credit_wallets where user_id=u for update;
   if coalesce(w,0)<1 then raise exception 'One credit is required to create a league'; end if;
   update clique_credit_wallets set balance=balance-1,updated_at=now() where user_id=u and balance>=1;
   if not found then raise exception 'One credit is required to create a league'; end if;
   insert into clique_credit_ledger(user_id,delta,reason,reference) values(u,-1,'league_create',l::text);
 end if;
 insert into clique_league_members(league_id,user_id,display_name,avatar) values(l,u,left(trim(p_name),24),coalesce(left(p_avatar,16),'😎'));
 insert into clique_league_log(league_id,body) values(l,'League created; recruitment is open for up to one hour.');
 insert into clique_league_notifications(user_id,league_id,kind,body) values(u,l,'created','Your league is open for players.');
 return l;
end $$;

create or replace function public.clique_league_join(p_league uuid,p_name text,p_avatar text,p_invite text default null,p_pay_with_credits boolean default true)
returns void language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare u uuid:=auth.uid(); x clique_leagues%rowtype; n integer; sub_ok boolean; active_count integer; w integer;
begin
 perform public.clique_require_verified_account();
 if u is null then raise exception 'Sign in required'; end if;
 perform pg_advisory_xact_lock(hashtextextended(u::text,0));
 if p_name is null or length(trim(p_name))<1 then raise exception 'Player name is required'; end if;
 select * into x from clique_leagues where id=p_league for update;
 if not found or x.status<>'recruiting' or x.recruit_deadline<=now() then raise exception 'Recruitment is closed'; end if;
 if x.visibility='private' and p_invite is distinct from x.invite_code then raise exception 'Invitation required'; end if;
 if exists(select 1 from clique_league_members where league_id=p_league and user_id=u) then return; end if;
 if p_name is null or length(trim(p_name))<1 then raise exception 'Player name is required'; end if;
 select count(*) into n from clique_league_members where league_id=p_league and state='joined';
 if n>=x.max_players then raise exception 'This league is full'; end if;
 select status='active' and current_period_end>now() into sub_ok from clique_plus_subscriptions where user_id=u;
 select count(*) into active_count from clique_league_members m join clique_leagues a on a.id=m.league_id where m.user_id=u and m.state='joined' and a.status in ('recruiting','active');
 if active_count>=10 then raise exception 'A player may have up to 10 active leagues'; end if;
 if coalesce(sub_ok,false) and not p_pay_with_credits then
 else
   if not p_pay_with_credits then raise exception 'An active Plus subscription or one league credit is required'; end if;
   select balance into w from clique_credit_wallets where user_id=u for update;
   if coalesce(w,0)<1 then raise exception 'One credit is required to join a league'; end if;
   update clique_credit_wallets set balance=balance-1,updated_at=now() where user_id=u and balance>=1;
   if not found then raise exception 'One credit is required to join a league'; end if;
   insert into clique_credit_ledger(user_id,delta,reason,reference) values(u,-1,'league_join',p_league::text||':'||u::text);
 end if;
 insert into clique_league_members(league_id,user_id,display_name,avatar) values(p_league,u,left(trim(p_name),24),coalesce(left(p_avatar,16),'😎'));
 insert into clique_league_log(league_id,body) values(p_league,left(trim(p_name),24)||' joined the league.');
 insert into clique_league_notifications(user_id,league_id,kind,body) values(x.host_id,p_league,'player_joined',left(trim(p_name),24)||' joined your league.');
end $$;

create or replace function public.clique_league_start(p_league uuid)
returns void language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare u uuid:=auth.uid(); x clique_leagues%rowtype; n integer; i integer;
begin
 perform public.clique_require_verified_account();
 if u is null then raise exception 'Sign in required'; end if;
 select * into x from clique_leagues where id=p_league for update;
 if x.host_id is distinct from u then raise exception 'Only the host can start this league'; end if;
 if x.status<>'recruiting' then raise exception 'League already started'; end if;
 select count(*) into n from clique_league_members where league_id=p_league and state='joined';
 if n<2 then raise exception 'At least two players are required'; end if;
 update clique_leagues set status='active',starts_at=now(),ends_at=now()+make_interval(days=>x.duration_days),current_round=1 where id=p_league;
 for i in 1..x.duration_days loop
   insert into clique_league_rounds(league_id,round_no,opens_at,deadline,status,current_open) values(p_league,i,now()+make_interval(days=>i-1),now()+make_interval(days=>i-1)+interval '1 hour','scheduled',false) on conflict(league_id,round_no) do nothing;
 end loop;
 insert into clique_league_log(league_id,body) values(p_league,'The first round opens when its scheduled start time arrives.');
 insert into clique_league_log(league_id,body) values(p_league,'One round opens every day at the same hour; decisions close one hour after it opens.');
 insert into clique_league_notifications(user_id,league_id,kind,body,dedupe_key) select user_id,p_league,'started','The league has officially started. Round 1 is open now.','started:'||p_league||':'||user_id from clique_league_members where league_id=p_league and state='joined' on conflict(dedupe_key) do nothing;
end $$;

create or replace function public.clique_league_open_round(p_round uuid)
returns void language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare r record;
begin
 perform public.clique_require_verified_account();
 select a.id,a.league_id,a.round_no,a.opens_at,a.deadline,a.status,l.status as league_status
 into r from public.clique_league_rounds a join public.clique_leagues l on l.id=a.league_id
 where a.id=p_round for update of a;
 if not found then raise exception 'Round not found'; end if;
 if not exists(select 1 from public.clique_league_members m where m.league_id=r.league_id and m.user_id=auth.uid() and m.state='joined') then raise exception 'Active league member required'; end if;
 if r.status='open' then return; end if;
 if r.status<>'scheduled' or r.league_status<>'active' then raise exception 'This round cannot be started'; end if;
 if r.opens_at>now() then raise exception 'This round opens at %',r.opens_at; end if;
 if r.deadline<=now() then raise exception 'This round window has passed'; end if;
 update public.clique_league_rounds set status='open',current_open=true where id=r.id;
 insert into public.clique_league_notifications(user_id,league_id,kind,body,due_at,dedupe_key)
 select m.user_id,r.league_id,case when v.delay=interval '0 minutes' then 'round_open' else 'round_reminder' end,
   'Round '||r.round_no||' is open. One round runs each day at this league''s scheduled hour; the decision closes in '||v.label||'.',r.opens_at+v.delay,
   'round:'||r.league_id||':'||r.round_no||':'||m.user_id||':'||v.label
 from public.clique_league_members m cross join (values(interval '0 minutes','1 hour'),(interval '30 minutes','30 minutes'),(interval '45 minutes','15 minutes'),(interval '55 minutes','5 minutes'),(interval '59 minutes','1 minute')) v(delay,label)
 where m.league_id=r.league_id and m.state='joined' on conflict(dedupe_key) do nothing;
 insert into public.clique_league_log(league_id,body) values(r.league_id,'Round '||r.round_no||' was opened by a league player.');
end $$;

create or replace function public.clique_league_decide(p_round uuid,p_target uuid)
returns void language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare u uuid:=auth.uid(); r clique_league_rounds%rowtype; x clique_leagues%rowtype;
begin
 perform public.clique_require_verified_account();
 if u is null then raise exception 'Sign in required'; end if;
 if u is null then raise exception 'Sign in required'; end if;
 select * into r from clique_league_rounds where id=p_round for update;
 select * into x from clique_leagues where id=r.league_id;
 if r.status<>'open' or r.deadline<=now() then raise exception 'This round is closed'; end if;
 if not exists(select 1 from clique_league_members where league_id=x.id and user_id=u and state='joined') then raise exception 'Active league member required'; end if;
 if not exists(select 1 from clique_league_members where league_id=x.id and user_id=p_target and state='joined') or p_target=u then raise exception 'Choose another active player'; end if;
 insert into clique_league_decisions(round_id,user_id,target_user_id,decision) values(p_round,u,p_target,case when x.mode='points' then 'support' else 'eliminate' end)
 on conflict(round_id,user_id) do update set target_user_id=excluded.target_user_id,decision=excluded.decision,submitted_at=now();
end $$;

create or replace function public.clique_league_chat_send(p_league uuid,p_body text,p_name text)
returns void language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
begin
 perform public.clique_require_verified_account();
 if auth.uid() is null or p_body is null or length(trim(p_body))=0 or p_name is null or length(trim(p_name))=0 then raise exception 'Message and player name are required'; end if;
 if length(trim(p_name))>24 then raise exception 'Player name is too long'; end if;
 if not exists(select 1 from clique_league_members where league_id=p_league and user_id=auth.uid() and state in ('joined','eliminated')) then raise exception 'League member required'; end if;
 insert into clique_league_chat(league_id,user_id,display_name,body) values(p_league,auth.uid(),left(trim(p_name),24),left(trim(p_body),500));
end $$;

create or replace function public.clique_league_forfeit(p_league uuid)
returns void language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare u uuid:=auth.uid();
begin
 perform public.clique_require_verified_account();
 if u is null then raise exception 'Sign in required'; end if;
 perform pg_advisory_xact_lock(hashtextextended(u::text,0));
 if not exists(select 1 from clique_league_members where league_id=p_league and user_id=u and state='joined') then raise exception 'No active league entry'; end if;
 update clique_league_members set state='forfeited' where league_id=p_league and user_id=u and state='joined';
 if not found then raise exception 'No active league entry'; end if;
 insert into clique_league_log(league_id,body) values(p_league,'A player forfeited.');
end $$;

create or replace function public.clique_league_invite(p_league uuid,p_email text)
returns void language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare l clique_leagues%rowtype;
begin
 perform public.clique_require_verified_account();
 select * into l from clique_leagues where id=p_league and host_id=auth.uid() and status='recruiting';
 if not found or l.visibility<>'private' then raise exception 'Only the host can invite to a recruiting private league'; end if;
 if p_email is null or p_email !~* '^[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}$' then raise exception 'Enter a valid email address'; end if;
 perform 1 from auth.users where lower(email)=lower(trim(p_email)) and id<>auth.uid();
 if not found then raise exception 'No Clique account matches this email. Send the private invite link instead.'; end if;
 insert into clique_league_notifications(user_id,league_id,kind,body)
 select id,p_league,'invite','You were invited to join '||l.title||'. Open Clique and use invite code '||l.invite_code||'.'
 from auth.users where lower(email)=lower(trim(p_email)) and id<>auth.uid();
end $$;

create or replace function public.clique_league_wallet()
returns jsonb language sql security definer set search_path=pg_catalog,public,pg_temp as $$
 select jsonb_build_object('credits',coalesce((select balance from clique_credit_wallets where user_id=auth.uid()),0),'plus',coalesce((select status='active' and current_period_end>now() from clique_plus_subscriptions where user_id=auth.uid()),false),'period_end',(select current_period_end from clique_plus_subscriptions where user_id=auth.uid())) from (select public.clique_is_verified_account() as ok) access where access.ok;
$$;

drop function if exists public.clique_league_public_list();
create or replace function public.clique_league_public_list()
returns table(id uuid,title text,visibility text,duration_days integer,mode text,status text,max_players integer,recruit_deadline timestamptz,created_at timestamptz,player_count bigint,host_id uuid,invite_code text)
language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
 select l.id,l.title,l.visibility,l.duration_days,l.mode,l.status,l.max_players,l.recruit_deadline,l.created_at,
   (select count(*) from public.clique_league_members m where m.league_id=l.id and m.state='joined'),l.host_id,null::text
 from public.clique_leagues l where public.clique_is_verified_account() and l.visibility='public' and l.status='recruiting' and l.recruit_deadline>now()
 order by l.created_at desc limit 100;
$$;

create or replace function public.clique_league_single(p_league uuid)
returns table(id uuid,host_id uuid,title text,visibility text,duration_days integer,mode text,status text,max_players integer,invite_code text,recruit_deadline timestamptz,starts_at timestamptz,ends_at timestamptz,current_round integer,created_at timestamptz)
language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
 select l.id,l.host_id,l.title,l.visibility,l.duration_days,l.mode,l.status,l.max_players,
   case when l.host_id=auth.uid() and l.visibility='private' then l.invite_code else null::text end,
   l.recruit_deadline,l.starts_at,l.ends_at,l.current_round,l.created_at
 from public.clique_leagues l where public.clique_is_verified_account() and l.id=p_league and public.clique_is_league_member(l.id);
$$;

create or replace function public.clique_credit_purchase(p_user uuid,p_credits integer,p_reference text)
returns void language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
begin
 if p_credits not in (1,5,10) or p_user is null or p_reference is null then raise exception 'Invalid credit purchase'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_user::text,0));
 if coalesce((select balance::bigint from clique_credit_wallets where user_id=p_user),0)+p_credits>2147483647 then raise exception 'Credit wallet storage limit reached'; end if;
 insert into clique_credit_ledger(user_id,delta,reason,reference) values(p_user,p_credits,'stripe_purchase',p_reference);
 insert into clique_credit_wallets(user_id,balance,updated_at) values(p_user,p_credits,now())
 on conflict(user_id) do update set balance=clique_credit_wallets.balance+excluded.balance,updated_at=now();
end $$;

drop function if exists public.clique_credit_pending_reserve(uuid,integer);
create or replace function public.clique_credit_pending_reserve(p_user uuid,p_credits integer)
returns text language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare amount bigint; reservation text := 'pending:'||gen_random_uuid()::text;
begin
 if p_user is null or p_credits not in (1,5,10) then raise exception 'Invalid credit pack'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_user::text,0));
 delete from clique_credit_pending where user_id=p_user and created_at<now()-interval '65 minutes';
 select coalesce((select balance::bigint from clique_credit_wallets where user_id=p_user),0)+coalesce((select sum(credits) from clique_credit_pending where user_id=p_user),0) into amount;
 if amount+p_credits>2147483647 then raise exception 'Credit wallet storage limit reached'; end if;
 insert into clique_credit_pending(session_id,user_id,credits) values(reservation,p_user,p_credits);
 return reservation;
end $$;

drop function if exists public.clique_credit_pending_release(uuid,integer);
create or replace function public.clique_credit_pending_release(p_reservation text)
returns void language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
begin
 delete from clique_credit_pending where session_id=p_reservation and session_id like 'pending:%';
end $$;

create or replace function public.clique_league_advance()
returns integer language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare r record; refund_member record; n integer:=0; podium uuid[]; target uuid; i integer; pts integer[]:=array[5,3,1]; active_count integer;
begin
 for r in select a.* from clique_league_rounds a join clique_leagues l on l.id=a.league_id where a.status='scheduled' and a.opens_at<=now() and l.status='active' order by a.opens_at limit 100 for update of a skip locked loop
   update clique_league_rounds set status='open',current_open=true where id=r.id;
   insert into clique_league_notifications(user_id,league_id,kind,body,due_at,dedupe_key)
   select m.user_id,r.league_id,case when v.delay=interval '0 minutes' then 'round_open' else 'round_reminder' end,
     'Round '||r.round_no||' is open. One round runs each day at this league''s scheduled hour; the decision closes in '||v.label||'.',r.opens_at+v.delay,
     'round:'||r.league_id||':'||r.round_no||':'||m.user_id||':'||v.label
   from clique_league_members m cross join (values(interval '0 minutes','1 hour'),(interval '30 minutes','30 minutes'),(interval '45 minutes','15 minutes'),(interval '55 minutes','5 minutes'),(interval '59 minutes','1 minute')) v(delay,label)
   where m.league_id=r.league_id and m.state='joined' on conflict(dedupe_key) do nothing;
 end loop;
 for r in select * from clique_leagues where status='recruiting' and recruit_deadline<=now() order by recruit_deadline limit 100 for update skip locked loop
   select count(*) into active_count from clique_league_members where league_id=r.id and state='joined';
   if active_count>=2 then
     update clique_leagues set status='active',starts_at=now(),ends_at=now()+make_interval(days=>duration_days),current_round=1 where id=r.id;
   insert into clique_league_rounds(league_id,round_no,opens_at,deadline,status,current_open) values(r.id,1,now(),now()+interval '1 hour','scheduled',false) on conflict(league_id,round_no) do nothing;
     for i in 2..r.duration_days loop
       insert into clique_league_rounds(league_id,round_no,opens_at,deadline,status,current_open) values(r.id,i,now()+make_interval(days=>i-1),now()+make_interval(days=>i-1)+interval '1 hour','scheduled',false) on conflict(league_id,round_no) do nothing;
     end loop;
     insert into clique_league_notifications(user_id,league_id,kind,body,dedupe_key) select user_id,r.id,'started','The league started automatically after recruitment closed. Round 1 is open.','started:'||r.id||':'||user_id from clique_league_members where league_id=r.id and state='joined' on conflict(dedupe_key) do nothing;
     insert into clique_league_log(league_id,body) values(r.id,'Recruitment closed and the league started automatically.');
   else
     update clique_leagues set status='canceled' where id=r.id;
     insert into clique_league_log(league_id,body) values(r.id,'League canceled because fewer than two players joined before recruitment closed.');
     insert into clique_league_notifications(user_id,league_id,kind,body,dedupe_key) select user_id,r.id,'canceled','This league was canceled because it did not reach two players.','canceled:'||r.id||':'||user_id from clique_league_members where league_id=r.id on conflict(dedupe_key) do nothing;
     for refund_member in
       select member.user_id from clique_league_members member
       where member.league_id=r.id and exists(
         select 1 from clique_credit_ledger paid where paid.user_id=member.user_id and paid.delta=-1
           and paid.reason in ('league_create','league_join')
           and paid.reference=case when member.user_id=r.host_id then r.id::text else r.id::text||':'||member.user_id::text end
       )
     loop
       insert into clique_credit_ledger(user_id,delta,reason,reference) values(refund_member.user_id,1,'league_cancel_refund','league_cancel_refund:'||r.id::text||':'||refund_member.user_id::text);
       insert into clique_credit_wallets(user_id,balance,updated_at) values(refund_member.user_id,1,now())
         on conflict(user_id) do update set balance=clique_credit_wallets.balance+1,updated_at=now();
     end loop;
   end if;
 end loop;
 for r in select a.*,l.mode,l.duration_days,l.status league_status from clique_league_rounds a join clique_leagues l on l.id=a.league_id where a.status='open' and a.deadline<=now() order by a.deadline limit 100 for update of a skip locked loop
   if r.league_status<>'active' then continue; end if;
   insert into clique_league_decisions(round_id,user_id,target_user_id,decision,is_automatic)
   select r.id,m.user_id,pick.user_id,case when r.mode='points' then 'support' else 'eliminate' end,true
   from clique_league_members m
   cross join lateral (select a.user_id from clique_league_members a where a.league_id=r.league_id and a.state='joined' and a.user_id<>m.user_id order by random() limit 1) pick
   where m.league_id=r.league_id and m.state='joined'
     and not exists(select 1 from clique_league_decisions d where d.round_id=r.id and d.user_id=m.user_id)
   on conflict(round_id,user_id) do nothing;
   select array_agg(target_user_id order by votes desc,target_user_id) into podium from (select d.target_user_id,count(*) votes from clique_league_decisions d where d.round_id=r.id group by d.target_user_id order by count(*) desc,d.target_user_id limit 3) s;
   if r.mode='points' then
     if podium is not null then for i in 1..coalesce(array_length(podium,1),0) loop update clique_league_members set score=score+pts[i] where league_id=r.league_id and user_id=podium[i] and state='joined'; end loop; end if;
   else
     target:=coalesce(podium[1],null);
     if target is not null then update clique_league_members set state='eliminated',placement=(select count(*) from clique_league_members where league_id=r.league_id and state<>'forfeited')-(select count(*) from clique_league_members where league_id=r.league_id and state='eliminated') where league_id=r.league_id and user_id=target and state='joined'; end if;
   end if;
   update clique_league_rounds set status='scored',current_open=false,result=jsonb_build_object('podium',to_jsonb(podium),'scored_at',now()) where id=r.id;
   update clique_leagues set current_round=r.round_no+1 where id=r.league_id;
   insert into clique_league_notifications(user_id,league_id,kind,body,dedupe_key)
   select m.user_id,r.league_id,'round_outcome',case when d.is_automatic then 'Your decision was made automatically because the round closed with no choice. Round '||r.round_no||' is complete; open your league to see the outcome and standings.' else 'Round '||r.round_no||' is complete. Open your league once to see its outcome and standings.' end,'outcome:'||r.league_id||':'||r.round_no||':'||m.user_id
   from clique_league_members m left join clique_league_decisions d on d.round_id=r.id and d.user_id=m.user_id
   where m.league_id=r.league_id and m.state in ('joined','eliminated','forfeited') on conflict(dedupe_key) do nothing;
 insert into clique_league_log(league_id,body) values(r.league_id,'Round '||r.round_no||' closed and the standings were updated.');
   select count(*) into active_count from clique_league_members where league_id=r.league_id and state='joined';
   if r.round_no>=r.duration_days or active_count<=1 then
     if r.mode='cutthroat' then
       with ranked as (select user_id,row_number() over(order by case state when 'joined' then 0 else 1 end,placement asc nulls last,score desc,joined_at asc) place from clique_league_members where league_id=r.league_id and state<>'forfeited') update clique_league_members m set placement=ranked.place,state='completed' from ranked where m.league_id=r.league_id and m.user_id=ranked.user_id;
     else
       with ranked as (select user_id,row_number() over(order by score desc,joined_at asc) place from clique_league_members where league_id=r.league_id and state<>'forfeited') update clique_league_members m set placement=ranked.place,state='completed' from ranked where m.league_id=r.league_id and m.user_id=ranked.user_id;
     end if;
     update clique_leagues set status='completed',current_round=r.round_no where id=r.league_id;
     insert into clique_league_log(league_id,body) values(r.league_id,'League complete. Final podium is available in standings.');
     insert into clique_league_notifications(user_id,league_id,kind,body,dedupe_key) select user_id,r.league_id,'league_complete','The league is complete. Final rankings are ready.','complete:'||r.league_id||':'||user_id from clique_league_members where league_id=r.league_id on conflict(dedupe_key) do nothing;
   end if;
   n:=n+1;
 end loop;
 return n;
end $$;

drop function if exists public.clique_league_player_list(uuid);
create or replace function public.clique_league_player_list(p_league uuid)
returns table(user_id uuid,display_name text,avatar text,state text,score integer,placement integer,joined_at timestamptz,host_id uuid)
language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
 select m.user_id,m.display_name,m.avatar,m.state,m.score,m.placement,m.joined_at,l.host_id
 from public.clique_league_members m
 join public.clique_leagues l on l.id=m.league_id
 where m.league_id=p_league and public.clique_is_verified_account() and public.clique_is_league_member(p_league)
 order by m.placement nulls last,m.score desc,m.joined_at;
$$;

drop function if exists public.clique_league_round_list(uuid);
create or replace function public.clique_league_round_list(p_league uuid)
returns table(id uuid,round_no integer,opens_at timestamptz,deadline timestamptz,status text,result jsonb,decision_target uuid,is_automatic boolean)
language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
 select r.id,r.round_no,r.opens_at,r.deadline,r.status,r.result,d.target_user_id,coalesce(d.is_automatic,false)
 from public.clique_league_rounds r left join public.clique_league_decisions d on d.round_id=r.id and d.user_id=auth.uid()
 where r.league_id=p_league and public.clique_is_verified_account() and public.clique_is_league_member(p_league) order by r.round_no;
$$;

create or replace function public.clique_league_log_list(p_league uuid)
returns table(id bigint,body text,created_at timestamptz)
language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
 select l.id,l.body,l.created_at from public.clique_league_log l
 where l.league_id=p_league and public.clique_is_verified_account() and public.clique_is_league_member(p_league) order by l.created_at desc limit 100;
$$;

create or replace function public.clique_league_chat_list(p_league uuid)
returns table(id bigint,user_id uuid,display_name text,body text,created_at timestamptz)
language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
 select c.id,c.user_id,c.display_name,c.body,c.created_at from public.clique_league_chat c
 where c.league_id=p_league and public.clique_is_verified_account() and public.clique_is_league_member(p_league) order by c.created_at desc limit 100;
$$;

create or replace function public.clique_league_notices()
returns table(id bigint,league_id uuid,kind text,body text)
language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
begin
 perform public.clique_require_verified_account();
 return query update public.clique_league_notifications n set read_at=now()
 where n.user_id=auth.uid() and n.read_at is null and n.due_at<=now()
 returning n.id,n.league_id,n.kind,n.body;
end $$;

revoke all on function public.clique_league_create(text,text,integer,text,integer,text,text,boolean) from public,anon,authenticated;
revoke all on function public.clique_league_join(uuid,text,text,text,boolean) from public,anon,authenticated;
revoke all on function public.clique_league_start(uuid) from public,anon,authenticated;
revoke all on function public.clique_league_open_round(uuid) from public,anon,authenticated;
revoke all on function public.clique_league_decide(uuid,uuid) from public,anon,authenticated;
revoke all on function public.clique_league_chat_send(uuid,text,text) from public,anon,authenticated;
revoke all on function public.clique_league_forfeit(uuid) from public,anon,authenticated;
revoke all on function public.clique_league_invite(uuid,text) from public,anon,authenticated;
revoke all on function public.clique_league_wallet() from public,anon,authenticated;
revoke all on function public.clique_league_public_list() from public,anon,authenticated;
revoke all on function public.clique_league_single(uuid) from public,anon,authenticated;
revoke all on function public.clique_credit_purchase(uuid,integer,text) from public,anon,authenticated;
revoke all on function public.clique_credit_pending_reserve(uuid,integer) from public,anon,authenticated;
revoke all on function public.clique_credit_pending_release(text) from public,anon,authenticated;
revoke all on function public.clique_league_advance() from public,anon,authenticated;
revoke all on function public.clique_league_player_list(uuid) from public,anon,authenticated;
revoke all on function public.clique_league_round_list(uuid) from public,anon,authenticated;
revoke all on function public.clique_league_log_list(uuid) from public,anon,authenticated;
revoke all on function public.clique_league_chat_list(uuid) from public,anon,authenticated;
grant execute on function public.clique_league_create(text,text,integer,text,integer,text,text,boolean),public.clique_league_join(uuid,text,text,text,boolean),public.clique_league_start(uuid),public.clique_league_open_round(uuid),public.clique_league_decide(uuid,uuid),public.clique_league_chat_send(uuid,text,text),public.clique_league_forfeit(uuid),public.clique_league_invite(uuid,text),public.clique_league_wallet() to authenticated;
revoke all on function public.clique_league_notices() from public,anon,authenticated;
grant execute on function public.clique_league_notices() to authenticated;
grant execute on function public.clique_league_public_list() to authenticated;
grant execute on function public.clique_league_single(uuid) to authenticated;
grant execute on function public.clique_credit_purchase(uuid,integer,text) to service_role;
grant execute on function public.clique_credit_pending_reserve(uuid,integer),public.clique_credit_pending_release(text) to service_role;
grant execute on function public.clique_league_advance() to service_role;
grant execute on function public.clique_league_player_list(uuid),public.clique_league_round_list(uuid),public.clique_league_log_list(uuid),public.clique_league_chat_list(uuid) to authenticated;

-- Optional Supabase Cron. Enable pg_cron first, then run:
-- select cron.schedule('clique-league-rounds','* * * * *','select public.clique_league_advance()');

commit;
