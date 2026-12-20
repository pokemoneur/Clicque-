-- Apply after the league, beta and duration migrations.
begin;
alter table public.clique_league_rounds add column if not exists round_type text;
alter table public.clique_league_rounds add column if not exists rule_data jsonb not null default '{}'::jsonb;
-- Round details are exposed through the filtered RPCs, which hide unrevealed effects.
revoke select on public.clique_league_rounds from authenticated;
create or replace function public.clique_assign_round_type()
returns trigger language plpgsql set search_path=pg_catalog,public,pg_temp as $$
declare m text;
begin
 select mode into m from public.clique_leagues where id=new.league_id;
 if m='points' and new.round_no=1 then new.round_type:='opening';
 elsif m='points' then
  new.round_type:=(array['secret','open','double_points','mystery','stall','double_vote','five_bonus','ai_fate','gamemaker'])[1+floor(random()*9)::integer];
 else
  new.round_type:='regular_random';
 end if;
 return new;
end $$;
drop trigger if exists clique_assign_round_type on public.clique_league_rounds;
create trigger clique_assign_round_type before insert on public.clique_league_rounds for each row execute function public.clique_assign_round_type();
update public.clique_league_rounds r set round_type=case when round_no=1 then 'opening' else 'secret' end where round_type is null;
create table if not exists public.clique_league_effects (
 league_id uuid not null references public.clique_leagues(id) on delete cascade,
 round_no integer not null, player_id uuid not null, effect text not null,
 primary key(league_id,round_no,player_id,effect)
);
create table if not exists public.clique_league_maker_choices (
 league_id uuid not null references public.clique_leagues(id) on delete cascade,
 round_no integer not null, maker uuid not null, targets uuid[] not null, delta integer not null check(delta in (-3,-2,-1,1,2,3)),
 primary key(league_id,round_no)
);
alter table public.clique_league_maker_choices enable row level security;
revoke all on public.clique_league_maker_choices from public,anon,authenticated;
create or replace function public.clique_league_maker_choose(p_round uuid,p_targets uuid[],p_delta integer)
returns void language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare r public.clique_league_rounds%rowtype; u uuid:=auth.uid(); n integer;
begin
 perform public.clique_require_verified_account();
 select * into r from public.clique_league_rounds where id=p_round for update;
 if r.status is distinct from 'open' or r.deadline<=now() or not public.clique_is_league_member(r.league_id)
 or not public.clique_round_effect(r.league_id,r.round_no,u,'gamemaker') then raise exception 'Gamemaker choice is unavailable'; end if;
 select coalesce((rule_data->>'maker_count')::integer,1) into n from public.clique_league_rounds where league_id=r.league_id and round_no=r.round_no-1;
 if p_delta not in (-3,-2,-1,1,2,3) or coalesce(cardinality(p_targets),0)<>coalesce(n,1)
 or (select count(distinct t) from unnest(p_targets) t)<>n then raise exception 'Invalid Gamemaker choice'; end if;
 if exists(select 1 from unnest(p_targets) t where not exists(
  select 1 from public.clique_league_members where league_id=r.league_id and user_id=t and state='joined'
  union all select 1 from public.clique_league_ai_members where league_id=r.league_id and id=t and state='joined'
 )) then raise exception 'Choose active players'; end if;
 insert into public.clique_league_maker_choices values(r.league_id,r.round_no,u,p_targets,p_delta)
 on conflict(league_id,round_no) do update set targets=excluded.targets,delta=excluded.delta;
end $$;
create or replace function public.clique_prepare_round(p_round uuid)
returns void language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare r public.clique_league_rounds%rowtype; effect_name text; amount integer; active_count integer; ghost_count integer;
begin
 select * into r from public.clique_league_rounds where id=p_round;
 if r.round_type='regular_random' then
  select (select count(*) from public.clique_league_members where league_id=r.league_id and state='joined')+
   (select count(*) from public.clique_league_ai_members where league_id=r.league_id and state='joined'),
   (select count(*) from public.clique_league_members where league_id=r.league_id and state='eliminated')+
   (select count(*) from public.clique_league_ai_members where league_id=r.league_id and state='eliminated')
  into active_count,ghost_count;
  update public.clique_league_rounds set round_type=(select v from unnest(
   array['secret','public','chain','clock','wheel','verdict','nomA','nomB','global']||
   case when ghost_count>0 then array['ghostA','ghostB','ghostV','jury'] else array[]::text[] end||
   case when active_count>=7 then array['killcard'] else array[]::text[] end
  ) v order by random() limit 1) where id=p_round returning * into r;
 end if;
 if r.round_type in ('killcard','jury') then
  insert into public.clique_league_effects(league_id,round_no,player_id,effect)
  select r.league_id,r.round_no,player_id,'selected' from (
   select user_id player_id from public.clique_league_members where league_id=r.league_id and state='joined'
   union all select id from public.clique_league_ai_members where league_id=r.league_id and state='joined'
  ) p order by random() limit case when r.round_type='killcard' then 1 else 2 end
  on conflict do nothing;
 end if;
 if r.round_type='mystery' then
  effect_name:=(array['gain','lose','block'])[1+floor(random()*3)::integer]; amount:=5;
 elsif r.round_type='five_bonus' then
  effect_name:=(array['gain','lose'])[1+floor(random()*2)::integer]; amount:=5;
 elsif r.round_type='ai_fate' then
  effect_name:=(array['gain','lose','block'])[1+floor(random()*3)::integer]; amount:=5;
 end if;
 update public.clique_league_rounds set rule_data=rule_data||jsonb_build_object('effect',effect_name,'amount',amount,'revealed',
  case when r.round_type in ('five_bonus','ai_fate') then random()<0.5 else false end,
  'maker_count',case when r.round_type='gamemaker' then (array[1,2,3])[case when random()<0.7 then 1 when random()<0.8 then 2 else 3 end] else 1 end,
  'weight',case when r.round_type='double_vote' then (array[3,5])[1+floor(random()*2)::integer] else 1 end)
 where id=p_round and not (rule_data ? 'prepared');
 update public.clique_league_rounds set rule_data=rule_data||'{"prepared":true}'::jsonb where id=p_round;
end $$;
alter table public.clique_league_effects enable row level security;
revoke all on public.clique_league_effects from public,anon,authenticated;
create or replace function public.clique_round_effect(p_league uuid,p_no integer,p_player uuid,p_effect text)
returns boolean language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
 select exists(select 1 from public.clique_league_effects where league_id=p_league and round_no=p_no and player_id=p_player and effect=p_effect);
$$;
create or replace function public.clique_guard_round_vote()
returns trigger language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare r public.clique_league_rounds%rowtype;
begin
 select * into r from public.clique_league_rounds where id=new.round_id;
 if public.clique_round_effect(r.league_id,r.round_no,new.user_id,'blocked') then
  raise exception 'Your vote is blocked for this round';
 end if;
 return new;
end $$;
drop trigger if exists clique_guard_round_vote on public.clique_league_decisions;
create trigger clique_guard_round_vote before insert or update on public.clique_league_decisions for each row execute function public.clique_guard_round_vote();
create or replace function public.clique_round_can_vote(p_round uuid,p_player uuid)
returns boolean language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
 select case
  when public.clique_round_effect(r.league_id,r.round_no,p_player,'blocked') then false
  when r.round_type='killcard' then public.clique_round_effect(r.league_id,r.round_no,p_player,'selected')
  when r.round_type in ('ghostV','ghostB') then exists(select 1 from public.clique_league_members where league_id=r.league_id and user_id=p_player and state='eliminated')
  when r.round_type='wheel' or r.round_type='verdict' or r.round_type='nomB' then false
  when r.round_type='jury' then public.clique_round_effect(r.league_id,r.round_no,p_player,'selected')
  else exists(select 1 from public.clique_league_members where league_id=r.league_id and user_id=p_player and state='joined')
 end from public.clique_league_rounds r where r.id=p_round;
$$;
revoke all on function public.clique_round_can_vote(uuid,uuid) from public,anon,authenticated;
create or replace function public.clique_league_decide(p_round uuid,p_target uuid)
returns void language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare u uuid:=auth.uid(); r public.clique_league_rounds%rowtype; m text;
begin
 perform public.clique_require_verified_account();
 select * into r from public.clique_league_rounds where id=p_round for update;
 select mode into m from public.clique_leagues where id=r.league_id;
 if r.status is distinct from 'open' or r.deadline<=now() then raise exception 'This round is closed'; end if;
 if not coalesce(public.clique_round_can_vote(p_round,u),false) then raise exception 'You cannot vote in this round'; end if;
 if p_target=u or not exists(
  select 1 from public.clique_league_members where league_id=r.league_id and user_id=p_target and state='joined'
  union all select 1 from public.clique_league_ai_members where league_id=r.league_id and id=p_target and state='joined'
 ) then raise exception 'Choose another active player'; end if;
 insert into public.clique_league_decisions(round_id,user_id,target_user_id,decision)
 values(p_round,u,p_target,case when m='points' then 'support' else 'eliminate' end)
 on conflict(round_id,user_id) do update set target_user_id=excluded.target_user_id,decision=excluded.decision,submitted_at=now();
end $$;
create or replace function public.clique_change_score(p_league uuid,p_player uuid,p_delta integer)
returns void language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
begin
 update public.clique_league_members set score=score+p_delta where league_id=p_league and user_id=p_player and state='joined';
 update public.clique_league_ai_members set score=score+p_delta where league_id=p_league and id=p_player and state='joined';
end $$;
create or replace function public.clique_league_round_rules(p_league uuid)
returns table(round_id uuid,round_type text,rule_data jsonb,blocked boolean,can_vote boolean)
language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
 select r.id,r.round_type,case when r.status='scored' or coalesce((r.rule_data->>'revealed')::boolean,false)
 then r.rule_data else r.rule_data-'effect'-'amount' end,
 public.clique_round_effect(p_league,r.round_no,auth.uid(),'blocked'),
 public.clique_round_can_vote(r.id,auth.uid())
 from public.clique_league_rounds r where r.league_id=p_league
 and public.clique_is_verified_account() and public.clique_is_league_member(p_league);
$$;
revoke all on function public.clique_round_effect(uuid,integer,uuid,text),public.clique_change_score(uuid,uuid,integer),public.clique_assign_round_type(),public.clique_league_round_rules(uuid) from public,anon,authenticated;
grant execute on function public.clique_league_round_rules(uuid) to authenticated;
revoke all on function public.clique_league_maker_choose(uuid,uuid[],integer) from public,anon,authenticated;
grant execute on function public.clique_league_maker_choose(uuid,uuid[],integer) to authenticated;
create or replace function public.clique_league_maker_status(p_league uuid)
returns table(round_no integer,target_count integer) language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
 select e.round_no,coalesce((r.rule_data->>'maker_count')::integer,1)
 from public.clique_league_effects e join public.clique_league_rounds r on r.league_id=e.league_id and r.round_no=e.round_no-1
 where e.league_id=p_league and e.player_id=auth.uid() and e.effect='gamemaker'
 and public.clique_is_verified_account() and public.clique_is_league_member(p_league);
$$;
revoke all on function public.clique_league_maker_status(uuid) from public,anon,authenticated;
grant execute on function public.clique_league_maker_status(uuid) to authenticated;
create or replace function public.clique_league_open_votes(p_round uuid)
returns table(voter_id uuid,target_id uuid) language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
 select d.user_id,d.target_user_id from public.clique_league_decisions d join public.clique_league_rounds r on r.id=d.round_id
 where r.id=p_round and r.round_type in ('open','public') and public.clique_is_verified_account() and public.clique_is_league_member(r.league_id)
 union all
 select d.ai_id,d.target_id from public.clique_league_ai_decisions d join public.clique_league_rounds r on r.id=d.round_id
 where r.id=p_round and r.round_type in ('open','public') and public.clique_is_verified_account() and public.clique_is_league_member(r.league_id);
$$;
revoke all on function public.clique_league_open_votes(uuid) from public,anon,authenticated;
grant execute on function public.clique_league_open_votes(uuid) to authenticated;


create or replace function public.clique_league_advance()
returns integer language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare r record; refund_member record; maker_choice record; n integer:=0; podium uuid[]; target uuid; i integer; pts integer[]:=array[5,3,1]; active_count integer; rules jsonb;
begin
 for r in select a.* from clique_league_rounds a join clique_leagues l on l.id=a.league_id where a.status='scheduled' and a.opens_at<=now() and l.status='active' order by a.opens_at limit 100 for update of a skip locked loop
   perform public.clique_prepare_round(r.id);
   update clique_league_rounds set status='open',current_open=true where id=r.id;
   insert into clique_league_ai_decisions(round_id,ai_id,target_id,decision)
   select r.id,b.id,pick.participant_id,case when l.mode='points' then 'support' else 'eliminate' end
   from clique_league_ai_members b join clique_leagues l on l.id=b.league_id
   cross join lateral (select participant_id from (select m.user_id participant_id from clique_league_members m where m.league_id=r.league_id and m.state='joined' union all select a.id participant_id from clique_league_ai_members a where a.league_id=r.league_id and a.state='joined') candidates where participant_id<>b.id order by random() limit 1) pick
   where b.league_id=r.league_id and b.state='joined' and not public.clique_round_effect(r.league_id,r.round_no,b.id,'blocked')
   and (r.round_type not in ('killcard','jury') or public.clique_round_effect(r.league_id,r.round_no,b.id,'selected'))
   and r.round_type not in ('wheel','verdict','ghostV','ghostB','nomB') on conflict(round_id,ai_id) do nothing;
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
revoke all on function public.clique_prepare_round(uuid),public.clique_guard_round_vote() from public,anon,authenticated;
commit;
