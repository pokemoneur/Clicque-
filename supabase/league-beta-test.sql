-- Clique league beta access and AI participant support.
-- Run after supabase/leagues.sql. Beta access is restricted to this verified account email.
begin;
create table if not exists public.clique_league_ai_members (
 id uuid primary key default gen_random_uuid(), league_id uuid not null references public.clique_leagues(id) on delete cascade,
 display_name text not null, avatar text not null default '🤖', ai_persona text not null default 'social',
 state text not null default 'joined' check(state in ('joined','eliminated','completed')),
 score integer not null default 0, placement integer, joined_at timestamptz not null default now(), unique(league_id,display_name)
);
create index if not exists clique_league_ai_members_league_idx on public.clique_league_ai_members(league_id,state);
create table if not exists public.clique_league_ai_decisions (
 round_id uuid not null references public.clique_league_rounds(id) on delete cascade,
 ai_id uuid not null references public.clique_league_ai_members(id) on delete cascade,
 target_id uuid not null, decision text not null check(decision in ('support','eliminate')),
 submitted_at timestamptz not null default now(), primary key(round_id,ai_id)
);
do $$ declare fk record; begin
 for fk in select con.conname from pg_constraint con join pg_attribute a on a.attrelid=con.conrelid and a.attnum=any(con.conkey)
 where con.contype='f' and con.conrelid='public.clique_league_decisions'::regclass and con.confrelid='auth.users'::regclass and a.attname='target_user_id' loop
   execute format('alter table public.clique_league_decisions drop constraint %I',fk.conname);
 end loop;
end $$;
alter table public.clique_league_chat alter column user_id drop not null;
alter table public.clique_league_chat add column if not exists is_ai boolean not null default false;
alter table public.clique_league_ai_members enable row level security;
alter table public.clique_league_ai_decisions enable row level security;
revoke all on table public.clique_league_ai_members,public.clique_league_ai_decisions from public,anon,authenticated;
grant select on table public.clique_league_ai_members,public.clique_league_ai_decisions to authenticated;
create or replace function public.clique_is_league_beta_user()
returns boolean language sql stable security definer set search_path=pg_catalog,public,auth,pg_temp as $$
 select public.clique_is_verified_account() and exists(select 1 from auth.users u where u.id=auth.uid() and lower(u.email)='charlesniagnebiz@gmail.com');
$$;
revoke all on function public.clique_is_league_beta_user() from public,anon,authenticated;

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
 select count(distinct m.league_id) into active_count from clique_league_members m join clique_leagues x on x.id=m.league_id where m.user_id=u and m.state='joined' and x.status in ('recruiting','active');
 if active_count>=10 then raise exception 'A player may have up to 10 active leagues'; end if;
 insert into clique_leagues(host_id,title,visibility,duration_days,mode,max_players) values(u,left(trim(p_title),48),p_visibility,p_days,p_mode,p_limit) returning id into l;
 if not public.clique_is_league_beta_user() and (not coalesce(sub_ok,false) or p_pay_with_credits) then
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
  select (select count(*) from clique_league_members where league_id=p_league and state='joined')+(select count(*) from clique_league_ai_members where league_id=p_league and state='joined') into n;
 if n>=x.max_players then raise exception 'This league is full'; end if;
 select status='active' and current_period_end>now() into sub_ok from clique_plus_subscriptions where user_id=u;
 select count(distinct m.league_id) into active_count from clique_league_members m join clique_leagues a on a.id=m.league_id where m.user_id=u and m.state='joined' and a.status in ('recruiting','active');
 if active_count>=10 then raise exception 'A player may have up to 10 active leagues'; end if;
 if public.clique_is_league_beta_user() then
   null;
 elsif coalesce(sub_ok,false) and not p_pay_with_credits then
   null;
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
 select (select count(*) from clique_league_members where league_id=p_league and state='joined')+(select count(*) from clique_league_ai_members where league_id=p_league and state='joined') into n;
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
 select * into r from clique_league_rounds where id=p_round for update;
 select * into x from clique_leagues where id=r.league_id;
 if r.status<>'open' or r.deadline<=now() then raise exception 'This round is closed'; end if;
 if not exists(select 1 from clique_league_members where league_id=x.id and user_id=u and state='joined') then raise exception 'Active league member required'; end if;
 if (not exists(select 1 from clique_league_members where league_id=x.id and user_id=p_target and state='joined') and not exists(select 1 from clique_league_ai_members where league_id=x.id and id=p_target and state='joined')) or p_target=u then raise exception 'Choose another active player'; end if;
 insert into clique_league_decisions(round_id,user_id,target_user_id,decision) values(p_round,u,p_target,case when x.mode='points' then 'support' else 'eliminate' end)
 on conflict(round_id,user_id) do update set target_user_id=excluded.target_user_id,decision=excluded.decision,submitted_at=now();
end $$;
create or replace function public.clique_league_invite_ai(p_league uuid,p_count integer)
returns integer language plpgsql security definer set search_path=pg_catalog,public,auth,pg_temp as $$
declare l clique_leagues%rowtype; v_name text; v_id uuid; added integer:=0; active_count integer; i integer;
begin
 perform public.clique_require_verified_account();
 if not public.clique_is_league_beta_user() then raise exception 'AI league testing is limited to the approved beta account'; end if;
 select * into l from public.clique_leagues where id=p_league and host_id=auth.uid() for update;
 if not found or l.status<>'recruiting' then raise exception 'Only the host can add AI players while recruitment is open'; end if;
 if p_count is null or p_count<1 or p_count>9 then raise exception 'Choose between 1 and 9 AI players'; end if;
 select (select count(*) from public.clique_league_members where league_id=p_league and state='joined')+(select count(*) from public.clique_league_ai_members where league_id=p_league and state='joined') into active_count;
 if active_count+p_count>l.max_players then raise exception 'There are only % open slots', l.max_players-active_count; end if;
 for i in 1..p_count loop
   select candidate into v_name from unnest(array['Ava','Milo','Nia','Kai','Zoe','Remy','Jade','Theo','Lumi']) with ordinality as names(candidate,rank)
   where not exists(select 1 from public.clique_league_members m where m.league_id=p_league and m.display_name=candidate)
     and not exists(select 1 from public.clique_league_ai_members b where b.league_id=p_league and b.display_name=candidate)
   order by rank limit 1;
   if v_name is null then raise exception 'No unused AI names remain for this party'; end if;
   v_id:=gen_random_uuid();
   insert into public.clique_league_ai_members(league_id,display_name,avatar,ai_persona) values(p_league,v_name,'🤖',(array['strategist','social','bold','quiet'])[1+floor(random()*4)::integer]) returning id into v_id;
   insert into public.clique_league_chat(league_id,user_id,display_name,body,is_ai) values(p_league,null,v_name,'I am in. Let us see how this league plays out.',true);
   added:=added+1;
 end loop;
 insert into public.clique_league_log(league_id,body) values(p_league,added||' AI player(s) joined the beta league.');
 return added;
end $$;
create or replace function public.clique_league_advance()
returns integer language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare r record; refund_member record; n integer:=0; podium uuid[]; target uuid; i integer; pts integer[]:=array[5,3,1]; active_count integer;
begin
 for r in select a.* from clique_league_rounds a join clique_leagues l on l.id=a.league_id where a.status='scheduled' and a.opens_at<=now() and l.status='active' order by a.opens_at limit 100 for update of a skip locked loop
   update clique_league_rounds set status='open',current_open=true where id=r.id;
   insert into clique_league_ai_decisions(round_id,ai_id,target_id,decision)
   select r.id,b.id,pick.participant_id,case when l.mode='points' then 'support' else 'eliminate' end
   from clique_league_ai_members b join clique_leagues l on l.id=b.league_id
   cross join lateral (select participant_id from (select m.user_id participant_id from clique_league_members m where m.league_id=r.league_id and m.state='joined' union all select a.id participant_id from clique_league_ai_members a where a.league_id=r.league_id and a.state='joined') candidates where participant_id<>b.id order by random() limit 1) pick
   where b.league_id=r.league_id and b.state='joined' on conflict(round_id,ai_id) do nothing;
   insert into clique_league_chat(league_id,user_id,display_name,body,is_ai)
   select r.league_id,null,b.display_name,(array['I am watching the vote count this round.','A quiet round can still shift the standings.','Let us see who backs their choice.'])[1+floor(random()*3)::integer],true
   from clique_league_ai_members b where b.league_id=r.league_id and b.state='joined' order by random() limit 1;
   insert into clique_league_notifications(user_id,league_id,kind,body,due_at,dedupe_key)
   select m.user_id,r.league_id,case when v.delay=interval '0 minutes' then 'round_open' else 'round_reminder' end,
     'Round '||r.round_no||' is open. One round runs each day at this league''s scheduled hour; the decision closes in '||v.label||'.',r.opens_at+v.delay,
     'round:'||r.league_id||':'||r.round_no||':'||m.user_id||':'||v.label
   from clique_league_members m cross join (values(interval '0 minutes','1 hour'),(interval '30 minutes','30 minutes'),(interval '45 minutes','15 minutes'),(interval '55 minutes','5 minutes'),(interval '59 minutes','1 minute')) v(delay,label)
   where m.league_id=r.league_id and m.state='joined' on conflict(dedupe_key) do nothing;
 end loop;
 for r in select * from clique_leagues where status='recruiting' and recruit_deadline<=now() order by recruit_deadline limit 100 for update skip locked loop
   select (select count(*) from clique_league_members where league_id=r.id and state='joined')+(select count(*) from clique_league_ai_members where league_id=r.id and state='joined') into active_count;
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
   select r.id,m.user_id,pick.participant_id,case when r.mode='points' then 'support' else 'eliminate' end,true
   from clique_league_members m
   cross join lateral (select participant_id from (select a.user_id participant_id from clique_league_members a where a.league_id=r.league_id and a.state='joined' union all select b.id participant_id from clique_league_ai_members b where b.league_id=r.league_id and b.state='joined') participants where participant_id<>m.user_id order by random() limit 1) pick
   where m.league_id=r.league_id and m.state='joined'
     and not exists(select 1 from clique_league_decisions d where d.round_id=r.id and d.user_id=m.user_id)
   on conflict(round_id,user_id) do nothing;
   select array_agg(target_id order by votes desc,target_id) into podium from (select votes.target_id,count(*) votes from (select d.target_user_id target_id from clique_league_decisions d where d.round_id=r.id union all select d.target_id from clique_league_ai_decisions d where d.round_id=r.id) votes group by votes.target_id order by count(*) desc,votes.target_id limit 3) s;
   if r.mode='points' then
     if podium is not null then for i in 1..coalesce(array_length(podium,1),0) loop update clique_league_members set score=score+pts[i] where league_id=r.league_id and user_id=podium[i] and state='joined'; update clique_league_ai_members set score=score+pts[i] where league_id=r.league_id and id=podium[i] and state='joined'; end loop; end if;
   else
     target:=coalesce(podium[1],null);
     if target is not null then update clique_league_members set state='eliminated',placement=(select count(*) from clique_league_members where league_id=r.league_id and state<>'forfeited')+(select count(*) from clique_league_ai_members where league_id=r.league_id and state<>'forfeited')-(select count(*) from clique_league_members where league_id=r.league_id and state='eliminated')-(select count(*) from clique_league_ai_members where league_id=r.league_id and state='eliminated') where league_id=r.league_id and user_id=target and state='joined'; update clique_league_ai_members set state='eliminated',placement=(select count(*) from clique_league_members where league_id=r.league_id and state<>'forfeited')+(select count(*) from clique_league_ai_members where league_id=r.league_id and state<>'forfeited')-(select count(*) from clique_league_members where league_id=r.league_id and state='eliminated')-(select count(*) from clique_league_ai_members where league_id=r.league_id and state='eliminated') where league_id=r.league_id and id=target and state='joined'; end if;
   end if;
   update clique_league_rounds set status='scored',current_open=false,result=jsonb_build_object('podium',to_jsonb(podium),'scored_at',now()) where id=r.id;
   update clique_leagues set current_round=r.round_no+1 where id=r.league_id;
   insert into clique_league_notifications(user_id,league_id,kind,body,dedupe_key)
   select m.user_id,r.league_id,'round_outcome',case when d.is_automatic then 'Your decision was made automatically because the round closed with no choice. Round '||r.round_no||' is complete; open your league to see the outcome and standings.' else 'Round '||r.round_no||' is complete. Open your league once to see its outcome and standings.' end,'outcome:'||r.league_id||':'||r.round_no||':'||m.user_id
   from clique_league_members m left join clique_league_decisions d on d.round_id=r.id and d.user_id=m.user_id
   where m.league_id=r.league_id and m.state in ('joined','eliminated','forfeited') on conflict(dedupe_key) do nothing;
 insert into clique_league_log(league_id,body) values(r.league_id,'Round '||r.round_no||' closed and the standings were updated.');
   select (select count(*) from clique_league_members where league_id=r.league_id and state='joined')+(select count(*) from clique_league_ai_members where league_id=r.league_id and state='joined') into active_count;
   if r.round_no>=r.duration_days or active_count<=1 then
     if r.mode='cutthroat' then
      with ranked as (select participant_id,row_number() over(order by case state when 'joined' then 0 else 1 end,placement asc nulls last,score desc,joined_at asc) place from (select user_id participant_id,state,placement,score,joined_at from clique_league_members where league_id=r.league_id and state<>'forfeited' union all select id participant_id,state,placement,score,joined_at from clique_league_ai_members where league_id=r.league_id and state<>'forfeited') participants) update clique_league_members m set placement=ranked.place,state='completed' from ranked where m.league_id=r.league_id and m.user_id=ranked.participant_id;
      with ranked as (select participant_id,row_number() over(order by case state when 'joined' then 0 else 1 end,placement asc nulls last,score desc,joined_at asc) place from (select user_id participant_id,state,placement,score,joined_at from clique_league_members where league_id=r.league_id and state<>'forfeited' union all select id participant_id,state,placement,score,joined_at from clique_league_ai_members where league_id=r.league_id and state<>'forfeited') participants) update clique_league_ai_members b set placement=ranked.place,state='completed' from ranked where b.league_id=r.league_id and b.id=ranked.participant_id;
     else
      with ranked as (select participant_id,row_number() over(order by score desc,joined_at asc) place from (select user_id participant_id,score,joined_at from clique_league_members where league_id=r.league_id and state<>'forfeited' union all select id participant_id,score,joined_at from clique_league_ai_members where league_id=r.league_id and state<>'forfeited') participants) update clique_league_members m set placement=ranked.place,state='completed' from ranked where m.league_id=r.league_id and m.user_id=ranked.participant_id;
      with ranked as (select participant_id,row_number() over(order by score desc,joined_at asc) place from (select user_id participant_id,score,joined_at from clique_league_members where league_id=r.league_id and state<>'forfeited' union all select id participant_id,score,joined_at from clique_league_ai_members where league_id=r.league_id and state<>'forfeited') participants) update clique_league_ai_members b set placement=ranked.place,state='completed' from ranked where b.league_id=r.league_id and b.id=ranked.participant_id;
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
create function public.clique_league_player_list(p_league uuid)
returns table(user_id uuid,display_name text,avatar text,state text,score integer,placement integer,joined_at timestamptz,host_id uuid,is_ai boolean)
language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
 select m.user_id,m.display_name,m.avatar,m.state,m.score,m.placement,m.joined_at,l.host_id,false
 from public.clique_league_members m join public.clique_leagues l on l.id=m.league_id
 where m.league_id=p_league and public.clique_is_verified_account() and public.clique_is_league_member(p_league)
 union all
 select b.id,b.display_name,b.avatar,b.state,b.score,b.placement,b.joined_at,l.host_id,true
 from public.clique_league_ai_members b join public.clique_leagues l on l.id=b.league_id
 where b.league_id=p_league and public.clique_is_verified_account() and public.clique_is_league_member(p_league)
 order by placement nulls last,score desc,joined_at;
$$;
create or replace function public.clique_league_chat_list(p_league uuid)
returns table(id bigint,user_id uuid,display_name text,body text,created_at timestamptz)
language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
 select c.id,c.user_id,c.display_name,c.body,c.created_at from public.clique_league_chat c
 where c.league_id=p_league and public.clique_is_verified_account() and public.clique_is_league_member(p_league) order by c.created_at desc limit 100;
$$;
create or replace function public.clique_league_public_list()
returns table(id uuid,title text,visibility text,duration_days integer,mode text,status text,max_players integer,recruit_deadline timestamptz,created_at timestamptz,player_count bigint,host_id uuid,invite_code text)
language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
 select l.id,l.title,l.visibility,l.duration_days,l.mode,l.status,l.max_players,l.recruit_deadline,l.created_at,
   (select count(*) from public.clique_league_members m where m.league_id=l.id and m.state='joined')+(select count(*) from public.clique_league_ai_members b where b.league_id=l.id and b.state='joined'),l.host_id,null::text
 from public.clique_leagues l where public.clique_is_verified_account() and l.visibility='public' and l.status='recruiting' and l.recruit_deadline>now()
 order by l.created_at desc limit 100;
$$;
create or replace function public.clique_league_wallet()
returns jsonb language sql security definer set search_path=pg_catalog,public,pg_temp as $$
 select jsonb_build_object('beta',public.clique_is_league_beta_user(),'credits',coalesce((select balance from clique_credit_wallets where user_id=auth.uid()),0),'plus',coalesce((select status='active' and current_period_end>now() from clique_plus_subscriptions where user_id=auth.uid()),false),'period_end',(select current_period_end from clique_plus_subscriptions where user_id=auth.uid())) from (select public.clique_is_verified_account() as ok) access where access.ok;
$$;
revoke all on function public.clique_league_create(text,text,integer,text,integer,text,text,boolean) from public,anon,authenticated;
revoke all on function public.clique_league_join(uuid,text,text,text,boolean) from public,anon,authenticated;
revoke all on function public.clique_league_start(uuid) from public,anon,authenticated;
revoke all on function public.clique_league_open_round(uuid) from public,anon,authenticated;
revoke all on function public.clique_league_decide(uuid,uuid) from public,anon,authenticated;
revoke all on function public.clique_league_invite_ai(uuid,integer) from public,anon,authenticated;
revoke all on function public.clique_league_player_list(uuid) from public,anon,authenticated;
revoke all on function public.clique_league_chat_list(uuid) from public,anon,authenticated;
revoke all on function public.clique_league_wallet() from public,anon,authenticated;
grant execute on function public.clique_league_create(text,text,integer,text,integer,text,text,boolean),public.clique_league_join(uuid,text,text,text,boolean),public.clique_league_start(uuid),public.clique_league_open_round(uuid),public.clique_league_decide(uuid,uuid),public.clique_league_invite_ai(uuid,integer),public.clique_league_player_list(uuid),public.clique_league_chat_list(uuid),public.clique_league_wallet() to authenticated;
grant execute on function public.clique_league_advance() to service_role;
drop policy if exists clique_ai_members_view on public.clique_league_ai_members;
create policy clique_ai_members_view on public.clique_league_ai_members for select to authenticated using(public.clique_is_league_member(league_id));
drop policy if exists clique_ai_decisions_view on public.clique_league_ai_decisions;
create policy clique_ai_decisions_view on public.clique_league_ai_decisions for select to authenticated using(exists(select 1 from public.clique_league_rounds r where r.id=round_id and r.status='scored' and public.clique_is_league_member(r.league_id)));
commit;
