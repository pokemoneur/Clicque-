-- Apply after league-email-scenarios.sql. Push consent is independent of email.
begin;
create table if not exists public.clique_push_devices (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 token text not null unique, platform text not null check(platform in ('ios','android')),
 enabled boolean not null default true, updated_at timestamptz not null default now()
);
create table if not exists public.clique_push_deliveries (
 job_id bigint not null references public.clique_league_email_jobs(id) on delete cascade,
 device_id uuid not null references public.clique_push_devices(id) on delete cascade,
 state text not null default 'pending' check(state in ('pending','sending','sent','failed','skipped')),
 attempts integer not null default 0, next_attempt timestamptz not null default now(),
 primary key(job_id,device_id)
);
alter table public.clique_push_devices enable row level security;
alter table public.clique_push_deliveries enable row level security;
revoke all on public.clique_push_devices,public.clique_push_deliveries from public,anon,authenticated;
create or replace function public.clique_push_register(p_token text,p_platform text)
returns void language plpgsql security definer set search_path=pg_catalog,public,auth,pg_temp as $$
begin
 if auth.uid() is null or not exists(select 1 from auth.users where id=auth.uid() and email_confirmed_at is not null)
 then raise exception 'Verified account required'; end if;
 if p_platform not in ('ios','android') or p_token is null or length(p_token) not between 20 and 4096
 then raise exception 'Invalid device'; end if;
 insert into public.clique_push_devices(user_id,token,platform) values(auth.uid(),p_token,p_platform)
 on conflict(token) do update set user_id=excluded.user_id,platform=excluded.platform,enabled=true,updated_at=now();
end $$;
create or replace function public.clique_push_disable(p_token text)
returns void language sql security definer set search_path=pg_catalog,public,auth,pg_temp as $$
 update public.clique_push_devices set enabled=false,updated_at=now() where user_id=auth.uid() and token=p_token;
$$;
create or replace function public.clique_push_claim()
returns table(job_id bigint,device_id uuid,token text,platform text,body text,league_id uuid)
language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
begin
 insert into public.clique_push_deliveries(job_id,device_id)
 select j.id,d.id from public.clique_league_email_jobs j join public.clique_push_devices d
 on d.user_id=j.user_id and d.enabled and d.updated_at<=j.due_at
 where j.due_at<=now() and j.due_at>now()-interval '24 hours'
 on conflict do nothing;
 update public.clique_push_deliveries p set state='skipped'
 from public.clique_league_email_jobs j,public.clique_push_devices d,public.clique_league_rounds r
 where p.job_id=j.id and p.device_id=d.id and r.id=j.round_id and p.state in ('pending','sending') and
 (not d.enabled or d.user_id<>j.user_id or
 not exists(select 1 from public.clique_league_members m where m.league_id=j.league_id and m.user_id=j.user_id and m.state<>'forfeited')
 or (j.scenario<>'rankings' and (r.status<>'open' or r.deadline<=now()))
 or (j.scenario in ('one_hour','ten_minutes') and exists(select 1 from public.clique_league_decisions v where v.round_id=j.round_id and v.user_id=j.user_id)));
 return query with picked as (
 select p.job_id,p.device_id from public.clique_push_deliveries p
 where p.state in ('pending','sending') and p.next_attempt<=now() and p.attempts<5
 order by p.job_id limit 50 for update skip locked
 ), claimed as (
 update public.clique_push_deliveries p set state='sending',attempts=p.attempts+1,next_attempt=now()+interval '10 minutes'
 from picked k where p.job_id=k.job_id and p.device_id=k.device_id returning p.job_id,p.device_id
 ) select c.job_id,c.device_id,d.token,d.platform,j.body,j.league_id from claimed c
 join public.clique_push_devices d on d.id=c.device_id join public.clique_league_email_jobs j on j.id=c.job_id;
end $$;
create or replace function public.clique_push_finish(p_job bigint,p_device uuid,p_result text)
returns void language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
begin
 if p_result not in ('sent','retry','invalid') then raise exception 'Invalid result'; end if;
 update public.clique_push_deliveries set state=case when p_result='sent' then 'sent' when p_result='invalid' or attempts>=5 then 'failed' else 'pending' end,
 next_attempt=now()+interval '10 minutes' where job_id=p_job and device_id=p_device and state='sending';
 if p_result='invalid' then update public.clique_push_devices set enabled=false where id=p_device; end if;
end $$;
revoke all on function public.clique_push_register(text,text),public.clique_push_disable(text),public.clique_push_claim(),public.clique_push_finish(bigint,uuid,text) from public,anon,authenticated;
grant execute on function public.clique_push_register(text,text),public.clique_push_disable(text) to authenticated;
grant execute on function public.clique_push_claim(),public.clique_push_finish(bigint,uuid,text) to service_role;
commit;
