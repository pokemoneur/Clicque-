-- Apply after the league migrations and league-email.sql.
-- Email-only queue: existing in-game notifications remain unchanged.
begin;
create table if not exists public.clique_league_email_jobs (
  id bigint generated always as identity primary key,
  league_id uuid not null references public.clique_leagues(id) on delete cascade,
  round_id uuid not null references public.clique_league_rounds(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  scenario text not null check (scenario in ('open','one_hour','ten_minutes','rankings')),
  body text not null, due_at timestamptz not null,
  state text not null default 'pending' check (state in ('pending','sending','sent','failed','skipped')),
  attempts integer not null default 0, next_attempt timestamptz not null default now(),
  unique(round_id,user_id,scenario)
);
alter table public.clique_league_email_jobs enable row level security;
revoke all on public.clique_league_email_jobs from public,anon,authenticated;
create index if not exists clique_email_jobs_due on public.clique_league_email_jobs(state,due_at);

create or replace function public.clique_schedule_scenario_emails()
returns trigger language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare title_text text;
begin
  if new.status not in ('open','scored') then return new; end if;
  if tg_op='UPDATE' and old.status=new.status then return new; end if;
  select title into title_text from public.clique_leagues where id=new.league_id;
  if new.status='open' then
    insert into public.clique_league_email_jobs(league_id,round_id,user_id,scenario,body,due_at)
    select new.league_id,new.id,m.user_id,v.scenario,
      case v.scenario
        when 'open' then 'Round '||new.round_no||' is now open in '||title_text||'. Open Clique to make your choice.'
        when 'one_hour' then 'One hour left to vote in round '||new.round_no||' of '||title_text||'.'
        when 'ten_minutes' then 'Ten minutes left to vote in round '||new.round_no||' of '||title_text||'.'
      end, v.due
    from public.clique_league_members m cross join lateral (values
      ('open'::text,new.opens_at),('one_hour',new.deadline-interval '1 hour'),
      ('ten_minutes',new.deadline-interval '10 minutes')
    ) v(scenario,due)
    where m.league_id=new.league_id and m.state='joined' and v.due>=new.opens_at
    on conflict(round_id,user_id,scenario) do nothing;
  else
    insert into public.clique_league_email_jobs(league_id,round_id,user_id,scenario,body,due_at)
    select new.league_id,new.id,m.user_id,'rankings',
      'Rankings are updated for round '||new.round_no||' of '||title_text||'. Open Clique to see the standings.',now()
    from public.clique_league_members m where m.league_id=new.league_id and m.state in ('joined','eliminated','completed')
    on conflict(round_id,user_id,scenario) do nothing;
  end if;
  return new;
end $$;
drop trigger if exists clique_scenario_emails on public.clique_league_rounds;
create trigger clique_scenario_emails after insert or update of status on public.clique_league_rounds
for each row execute function public.clique_schedule_scenario_emails();

-- Negative IDs identify this queue to the existing email worker.
create or replace function public.clique_email_claim()
returns table(notification_id bigint,recipient text,body text)
language plpgsql security definer set search_path=pg_catalog,public,auth,pg_temp as $$
begin
  update public.clique_league_email_jobs j set state='skipped'
  where j.state in ('pending','sending') and j.due_at<=now() and (
    not exists(select 1 from public.clique_email_preferences p where p.user_id=j.user_id and p.enabled and p.updated_at<=j.due_at)
    or not exists(select 1 from public.clique_league_members m where m.league_id=j.league_id and m.user_id=j.user_id and m.state<>'forfeited')
    or (j.scenario<>'rankings' and exists(select 1 from public.clique_league_rounds r where r.id=j.round_id and (r.status<>'open' or r.deadline<=now())))
    or (j.scenario in ('one_hour','ten_minutes') and exists(select 1 from public.clique_league_decisions d where d.round_id=j.round_id and d.user_id=j.user_id))
  );
  return query with selected as (
    select j.id from public.clique_league_email_jobs j
    join auth.users u on u.id=j.user_id and u.email_confirmed_at is not null and u.email is not null
    where j.state in ('pending','sending') and j.due_at<=now() and j.next_attempt<=now() and j.attempts<5
    order by j.due_at limit 20 for update of j skip locked
  ), claimed as (
    update public.clique_league_email_jobs j set state='sending',attempts=j.attempts+1,next_attempt=now()+interval '10 minutes'
    from selected s where j.id=s.id returning j.id,j.user_id,j.body
  ) select -c.id,u.email::text,c.body from claimed c join auth.users u on u.id=c.user_id;
end $$;
create or replace function public.clique_email_finish(p_id bigint,p_success boolean)
returns void language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
begin
  if p_id<0 then
    update public.clique_league_email_jobs set state=case when p_success then 'sent' when attempts>=5 then 'failed' else 'pending' end,
      next_attempt=now()+interval '10 minutes' where id=-p_id and state='sending';
  else
    update public.clique_email_deliveries set state=case when p_success then 'sent' when attempts>=5 then 'failed' else 'pending' end,
      next_attempt=now()+interval '10 minutes',updated_at=now() where notification_id=p_id and state='sending';
  end if;
end $$;
revoke all on function public.clique_schedule_scenario_emails(),public.clique_email_claim(),public.clique_email_finish(bigint,boolean) from public,anon,authenticated;
grant execute on function public.clique_email_claim(),public.clique_email_finish(bigint,boolean) to service_role;
commit;
