-- Apply in Supabase SQL Editor after league-access-and-reset and league-vote-timing.
-- Preserves scored rounds, votes, and completed leagues.
begin;
create or replace function public.clique_schedule_round_window()
returns trigger language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare p text; tz text; game_start timestamptz; local_start timestamp; local_now timestamp;
begin
 select round_start_period,round_timezone,starts_at into p,tz,game_start from public.clique_leagues where id=new.league_id;
 if game_start is null or tz is null then return new; end if;
 local_now:=game_start at time zone tz;
 local_start:=date_trunc('day',local_now)+case when p='noon' then interval '12 hours' else interval '0 hours' end;
 if date_trunc('minute',local_start)<date_trunc('minute',local_now) then local_start:=local_start+interval '1 day'; end if;
 local_start:=local_start+make_interval(days=>new.round_no-1);
 new.opens_at:=case when new.round_no=1 and local_start<=local_now then game_start else local_start at time zone tz end;
 new.deadline:=new.opens_at+interval '12 hours';
 return new;
end $$;
drop trigger if exists clique_schedule_round_window on public.clique_league_rounds;
create trigger clique_schedule_round_window before insert on public.clique_league_rounds for each row execute function public.clique_schedule_round_window();
create or replace function public.clique_daily_vote_window()
returns trigger language plpgsql as $$
begin
 if new.status in ('scheduled','open') then new.deadline:=new.opens_at+interval '12 hours'; end if;
 return new;
end $$;
drop trigger if exists clique_daily_vote_window on public.clique_league_rounds;
create trigger clique_daily_vote_window before insert or update of opens_at,status on public.clique_league_rounds for each row execute function public.clique_daily_vote_window();
-- Schedule future reminders relative to the actual deadline, including legacy keys.
create or replace function public.clique_place_12h_vote_reminders()
returns trigger language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare parts text[]; closing timestamptz; lead_time interval;
begin
 if new.kind<>'round_reminder' or new.dedupe_key is null or new.dedupe_key not like 'round:%' then return new; end if;
 parts:=string_to_array(new.dedupe_key,':');
 if cardinality(parts)<5 then return new; end if;
 lead_time:=case parts[5] when '1 hour' then interval '1 hour' when '30 minutes' then interval '30 minutes'
 when '15 minutes' then interval '15 minutes' when '5 minutes' then interval '5 minutes' when '10 minutes' then interval '10 minutes' when '1 minute' then interval '1 minute' else null end;
 if lead_time is null then return new; end if;
 select deadline into closing from public.clique_league_rounds where league_id=parts[2]::uuid and round_no=parts[3]::integer;
 if closing is not null then new.due_at:=closing-lead_time; end if;
 return new;
end $$;
drop trigger if exists clique_place_12h_vote_reminders on public.clique_league_notifications;
create trigger clique_place_12h_vote_reminders before insert on public.clique_league_notifications for each row execute function public.clique_place_12h_vote_reminders();

create or replace function public.clique_league_advance()
returns integer language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare r record; refund_member record; maker_choice record; n integer:=0; podium uuid[]; target uuid; i integer; pts integer[]:=array[5,3,1]; active_count integer; rules jsonb;
begin
 for r in select * from clique_leagues where status='recruiting' and recruit_deadline<=now() order by recruit_deadline limit 100 for update skip locked loop
   select (select count(*) from clique_league_members where league_id=r.id and state='joined')+(select count(*) from clique_league_ai_members where league_id=r.id and state='joined') into active_count;
   if active_count>=2 then
     if r.mode='cutthroat' then r.duration_days:=active_count; end if;
     update clique_leagues set status='active',duration_days=r.duration_days,starts_at=now(),ends_at=now()+make_interval(days=>r.duration_days),current_round=1 where id=r.id;
   insert into clique_league_rounds(league_id,round_no,opens_at,deadline,status,current_open) values(r.id,1,now(),now()+interval '12 hours','scheduled',false) on conflict(league_id,round_no) do nothing;
     for i in 2..r.duration_days loop
       insert into clique_league_rounds(league_id,round_no,opens_at,deadline,status,current_open) values(r.id,i,now()+make_interval(days=>i-1),now()+make_interval(days=>i-1)+interval '12 hours','scheduled',false) on conflict(league_id,round_no) do nothing;
     end loop;
     insert into clique_league_notifications(user_id,league_id,kind,body,dedupe_key) select user_id,r.id,'started','The league started after recruitment closed. Round 1 opens at the selected daily hour.','started:'||r.id||':'||user_id from clique_league_members where league_id=r.id and state='joined' on conflict(dedupe_key) do nothing;
     insert into clique_league_log(league_id,body) values(r.id,'Recruitment closed. The league started. Voting opens at the selected daily hour for 12 hours; the remaining 12 hours are for results and standings.');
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
 for r in select a.* from clique_league_rounds a join clique_leagues l on l.id=a.league_id where a.status='scheduled' and a.opens_at<=now() and l.status='active' order by a.opens_at limit 100 for update of a skip locked loop
   perform public.clique_prepare_round(r.id);
   update clique_league_rounds set status='open',current_open=true where id=r.id;
   insert into clique_league_chat(league_id,user_id,display_name,body,is_ai)
   select r.league_id,null,b.display_name,(array['I am watching the vote count this round.','A quiet round can still shift the standings.','Let us see who backs their choice.'])[1+floor(random()*3)::integer],true
   from clique_league_ai_members b where b.league_id=r.league_id and b.state='joined' order by random() limit 1;
   insert into clique_league_notifications(user_id,league_id,kind,body,due_at,dedupe_key)
   select m.user_id,r.league_id,case when v.delay=interval '0 minutes' then 'round_open' else 'round_reminder' end,
     case when v.delay=interval '0 minutes' then 'Round '||r.round_no||' is open for 12 hours. Voting closes at '||to_char(r.deadline at time zone 'UTC','YYYY-MM-DD HH24:MI')||' UTC.' else 'Round '||r.round_no||' closes in '||v.label||'.' end,r.opens_at+v.delay,
     'round:'||r.league_id||':'||r.round_no||':'||m.user_id||':'||v.label
   from clique_league_members m cross join (values(interval '0 minutes','12 hours'),(interval '11 hours','1 hour'),(interval '11 hours 50 minutes','10 minutes')) v(delay,label)
   where m.league_id=r.league_id and m.state='joined' on conflict(dedupe_key) do nothing;
 end loop;
 insert into public.clique_league_ai_decisions(round_id,ai_id,target_id,decision)
 select ar.id,b.id,pick.participant_id,case when l.mode='points' then 'support' else 'eliminate' end
 from public.clique_league_ai_vote_schedule v join public.clique_league_rounds ar on ar.id=v.round_id
 join public.clique_leagues l on l.id=ar.league_id join public.clique_league_ai_members b on b.id=v.ai_id
 cross join lateral (select participant_id from (
  select m.user_id participant_id from public.clique_league_members m where m.league_id=ar.league_id and m.state='joined'
  union all select x.id from public.clique_league_ai_members x where x.league_id=ar.league_id and x.state='joined'
 ) candidates where participant_id<>b.id order by random() limit 1) pick
 where v.vote_at<=now() and ar.status='open' and b.state='joined' and l.status='active'
 and not public.clique_round_effect(ar.league_id,ar.round_no,b.id,'blocked')
 and (ar.round_type not in ('killcard','jury') or public.clique_round_effect(ar.league_id,ar.round_no,b.id,'selected'))
 and ar.round_type not in ('wheel','verdict','ghostV','ghostB','nomB')
 on conflict(round_id,ai_id) do nothing;
 for r in select a.*,l.mode,l.duration_days,l.status league_status from clique_league_rounds a join clique_leagues l on l.id=a.league_id where a.status='open' and a.deadline<=now() order by a.deadline limit 100 for update of a skip locked loop
   if r.league_status<>'active' then continue; end if;
   insert into clique_league_decisions(round_id,user_id,target_user_id,decision,is_automatic)
   select r.id,m.user_id,pick.participant_id,case when r.mode='points' then 'support' else 'eliminate' end,true
   from clique_league_members m
   cross join lateral (select participant_id from (select a.user_id participant_id from clique_league_members a where a.league_id=r.league_id and a.state='joined' union all select b.id participant_id from clique_league_ai_members b where b.league_id=r.league_id and b.state='joined') participants where participant_id<>m.user_id order by random() limit 1) pick
   where m.league_id=r.league_id and public.clique_round_can_vote(r.id,m.user_id)
     and not exists(select 1 from clique_league_decisions d where d.round_id=r.id and d.user_id=m.user_id)
   on conflict(round_id,user_id) do nothing;
   select array_agg(target_id order by votes desc,target_id) into podium from (
    select target_id,sum(weight) votes from (
     select d.target_user_id target_id,case when public.clique_round_effect(r.league_id,r.round_no,d.user_id,'weight') then 5 when public.clique_round_effect(r.league_id,r.round_no,d.user_id,'weight3') then 3 else 1 end weight from clique_league_decisions d where d.round_id=r.id and not public.clique_round_effect(r.league_id,r.round_no,d.user_id,'blocked')
     union all select d.target_id,case when public.clique_round_effect(r.league_id,r.round_no,d.ai_id,'weight') then 5 when public.clique_round_effect(r.league_id,r.round_no,d.ai_id,'weight3') then 3 else 1 end from clique_league_ai_decisions d where d.round_id=r.id and not public.clique_round_effect(r.league_id,r.round_no,d.ai_id,'blocked')
    ) v group by target_id order by sum(weight) desc,target_id limit 3
   ) ranked;
   if r.mode='points' then
    insert into public.clique_league_maker_choices(league_id,round_no,maker,targets,delta)
    select r.league_id,r.round_no,e.player_id,
     array(select player_id from (
      select user_id player_id from clique_league_members where league_id=r.league_id and state='joined'
      union all select id from clique_league_ai_members where league_id=r.league_id and state='joined'
     ) p order by random() limit coalesce((select (rule_data->>'maker_count')::integer from clique_league_rounds where league_id=r.league_id and round_no=r.round_no-1),1)),
     (array[-3,-2,-1,1,2,3])[1+floor(random()*6)::integer]
    from public.clique_league_effects e where e.league_id=r.league_id and e.round_no=r.round_no and e.effect='gamemaker'
     and exists(select 1 from clique_league_ai_members where league_id=r.league_id and id=e.player_id and state='joined')
    on conflict do nothing;
    for maker_choice in select * from public.clique_league_maker_choices where league_id=r.league_id and round_no=r.round_no loop
     foreach target in array maker_choice.targets loop
      perform public.clique_change_score(r.league_id,target,maker_choice.delta);
     end loop;
    end loop;
    select rule_data into rules from clique_league_rounds where id=r.id;
    if r.round_type in ('opening','secret','open','double_points','double_vote','gamemaker') then
     for i in 1..coalesce(array_length(podium,1),0) loop
      perform public.clique_change_score(r.league_id,podium[i],pts[i]*case when r.round_type='double_points' then 2 else 1 end);
     end loop;
    elsif r.round_type='stall' then
     for i in 1..coalesce(array_length(podium,1),0) loop
      perform public.clique_change_score(r.league_id,podium[i],pts[i]);
      insert into clique_league_effects values(r.league_id,r.round_no+1,podium[i],'blocked') on conflict do nothing;
     end loop;
    elsif r.round_type in ('mystery','five_bonus') then
     if podium[1] is not null then
      if rules->>'effect'='block' then insert into clique_league_effects values(r.league_id,r.round_no+1,podium[1],'blocked') on conflict do nothing;
      else perform public.clique_change_score(r.league_id,podium[1],case when rules->>'effect'='gain' then 5 else -5 end); end if;
     end if;
    elsif r.round_type='ai_fate' then
     select participant_id into target from (
      select user_id participant_id,score from clique_league_members where league_id=r.league_id and state='joined'
      union all select id,score from clique_league_ai_members where league_id=r.league_id and state='joined'
     ) players order by score desc,participant_id limit 1;
     if rules->>'effect'='block' then insert into clique_league_effects values(r.league_id,r.round_no+1,target,'blocked') on conflict do nothing;
     else perform public.clique_change_score(r.league_id,target,case when rules->>'effect'='gain' then 5 else -5 end); end if;
    end if;
    if r.round_type='double_vote' and podium[1] is not null then
     insert into clique_league_effects values(r.league_id,r.round_no+1,podium[1],case when (rules->>'weight')::integer=3 then 'weight3' else 'weight' end) on conflict do nothing;
    end if;
    if r.round_type='gamemaker' and podium[1] is not null then
     insert into clique_league_effects values(r.league_id,r.round_no+1,podium[1],'gamemaker') on conflict do nothing;
    end if;
   else
    target:=podium[1];
    if r.round_type in ('wheel','verdict','nomB') then
     select player_id into target from (
      select user_id player_id,score from clique_league_members where league_id=r.league_id and state='joined'
      union all select id,score from clique_league_ai_members where league_id=r.league_id and state='joined'
     ) players order by case when r.round_type='verdict' then score else 0 end desc,random() limit 1;
    end if;
    if target is not null then
     update clique_league_members set state='eliminated',placement=(select count(*) from clique_league_members where league_id=r.league_id and state<>'forfeited')+(select count(*) from clique_league_ai_members where league_id=r.league_id)-(select count(*) from clique_league_members where league_id=r.league_id and state='eliminated')-(select count(*) from clique_league_ai_members where league_id=r.league_id and state='eliminated') where league_id=r.league_id and user_id=target and state='joined';
     update clique_league_ai_members set state='eliminated' where league_id=r.league_id and id=target and state='joined';
    end if;
   end if;
   update clique_league_rounds set status='scored',current_open=false,result=jsonb_build_object('podium',to_jsonb(podium),'eliminated',case when r.mode='cutthroat' then target else null end,'scored_at',now()) where id=r.id;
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
   insert into clique_league_rounds(league_id,round_no,opens_at,deadline,status,current_open) values(p_league,i,now()+make_interval(days=>i-1),now()+make_interval(days=>i-1)+interval '12 hours','scheduled',false) on conflict(league_id,round_no) do nothing;
 end loop;
 insert into clique_league_log(league_id,body) values(p_league,'League started. Round 1 opens at the selected daily hour, or immediately if the league starts at that hour.');
 insert into clique_league_log(league_id,body) values(p_league,'One round opens daily at the selected hour. Voting lasts 12 hours, followed by 12 hours for results and standings.');
 insert into clique_league_notifications(user_id,league_id,kind,body,dedupe_key) select user_id,p_league,'started','The league has started. Round 1 follows the selected daily schedule.','started:'||p_league||':'||user_id from clique_league_members where league_id=p_league and state='joined' on conflict(dedupe_key) do nothing;
perform public.clique_league_advance();
end $$;
-- Repair only unscored rounds in active leagues. Anchor the daily schedule to
-- the chosen local opening hour. A start in the opening minute opens immediately.
with anchors as (
 select l.id,l.starts_at,l.round_timezone tz,
 date_trunc('day',l.starts_at at time zone l.round_timezone)
 +case when l.round_start_period='noon' then interval '12 hours' else interval '0 hours' end as local_anchor,
 l.starts_at at time zone l.round_timezone as local_start
 from public.clique_leagues l where l.status='active' and l.starts_at is not null
), times as (
 select id,starts_at,tz,local_start,case when date_trunc('minute',local_anchor)<date_trunc('minute',local_start)
 then local_anchor+interval '1 day' else local_anchor end as anchor from anchors
), changes as (
 select r.id,case when r.round_no=1 and t.anchor<=t.local_start then t.starts_at
 else (t.anchor+make_interval(days=>r.round_no-1)) at time zone t.tz end as opening
 from public.clique_league_rounds r join times t on t.id=r.league_id where r.status='scheduled'
)
update public.clique_league_rounds r set opens_at=c.opening,deadline=c.opening+interval '12 hours'
from changes c where r.id=c.id;
update public.clique_league_rounds r set deadline=r.opens_at+interval '12 hours'
from public.clique_leagues l where l.id=r.league_id and l.status='active' and r.status='open'
and r.deadline<>r.opens_at+interval '12 hours';
-- Explain the new rules once for each current league.
insert into public.clique_league_log(league_id,body)
select l.id,'Schedule updated: one round opens daily at the host’s chosen time. Voting lasts 12 hours. The remaining 12 hours are for results and standings. Round 1 opens immediately if the league starts during the opening minute.'
from public.clique_leagues l where l.status in ('active','recruiting')
and not exists(select 1 from public.clique_league_log g where g.league_id=l.id and g.body like 'Schedule updated: one round opens daily%');
-- Open any scheduled round that is due, and settle any expired rounds.
select public.clique_league_advance();
commit;
