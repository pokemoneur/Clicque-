-- Apply after the existing league and beta migrations.
-- Keep previously created Cutthroat leagues valid.
begin;
alter table public.clique_leagues drop constraint if exists clique_leagues_duration_days_check;
alter table public.clique_leagues add constraint clique_leagues_duration_days_check check ((mode='points' and duration_days in (7,14,30)) or (mode='cutthroat' and (duration_days between 2 and 10 or duration_days in (14,30))));
create or replace function public.clique_league_create(p_title text,p_visibility text,p_days integer,p_mode text,p_limit integer,p_name text,p_avatar text,p_pay_with_credits boolean default true)
returns uuid language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare u uuid:=auth.uid(); l uuid; active_count integer; sub_ok boolean; w integer;
begin
 perform public.clique_require_verified_account();
 if u is null then raise exception 'Sign in required'; end if;
 perform pg_advisory_xact_lock(hashtextextended(u::text,0));
 if p_title is null or length(trim(p_title))<2 or p_name is null or length(trim(p_name))<1 then raise exception 'League name and player name are required'; end if;
 if (p_mode='points' and p_days not in (7,14,30)) or p_mode not in ('cutthroat','points') or p_visibility not in ('private','public') or p_limit not between 2 and 10 then raise exception 'Invalid league settings'; end if;
 select status='active' and current_period_end>now() into sub_ok from clique_plus_subscriptions where user_id=u;
 select count(distinct m.league_id) into active_count from clique_league_members m join clique_leagues x on x.id=m.league_id where m.user_id=u and m.state='joined' and x.status in ('recruiting','active');
 if active_count>=10 then raise exception 'A player may have up to 10 active leagues'; end if;
 insert into clique_leagues(host_id,title,visibility,duration_days,mode,max_players) values(u,left(trim(p_title),48),p_visibility,case when p_mode='cutthroat' then p_limit else p_days end,p_mode,p_limit) returning id into l;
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
 if x.mode='cutthroat' then x.duration_days:=n; end if;
 update clique_leagues set status='active',duration_days=x.duration_days,starts_at=now(),ends_at=now()+make_interval(days=>x.duration_days),current_round=1 where id=p_league;
 for i in 1..x.duration_days loop
   insert into clique_league_rounds(league_id,round_no,opens_at,deadline,status,current_open) values(p_league,i,now()+make_interval(days=>i-1),now()+make_interval(days=>i-1)+interval '1 hour','scheduled',false) on conflict(league_id,round_no) do nothing;
 end loop;
 insert into clique_league_log(league_id,body) values(p_league,'The first round opens when its scheduled start time arrives.');
 insert into clique_league_log(league_id,body) values(p_league,'One round opens every day at the same hour; decisions close one hour after it opens.');
 insert into clique_league_notifications(user_id,league_id,kind,body,dedupe_key) select user_id,p_league,'started','The league has officially started. Round 1 is open now.','started:'||p_league||':'||user_id from clique_league_members where league_id=p_league and state='joined' on conflict(dedupe_key) do nothing;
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
     if r.mode='cutthroat' then r.duration_days:=active_count; end if;
     update clique_leagues set status='active',duration_days=r.duration_days,starts_at=now(),ends_at=now()+make_interval(days=>r.duration_days),current_round=1 where id=r.id;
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
commit;
