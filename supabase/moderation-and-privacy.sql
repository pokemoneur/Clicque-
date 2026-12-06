-- Clique private report intake and account deletion requests.
-- Apply to a staging project first. This migration deliberately gives ordinary
-- clients no read/update/delete privileges on either table.
begin;

create table if not exists public.clique_user_reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid,
  target_id uuid,
  room_code text not null check (length(room_code) between 1 and 32),
  message_excerpt text not null check (length(message_excerpt) between 1 and 240),
  reason text not null check (reason in ('harassment','hate','threat','spam','private_information','other')),
  details text not null default '' check (length(details) <= 500),
  status text not null default 'pending' check (status in ('pending','reviewing','actioned','no_violation','escalated')),
  moderator_notes text not null default '' check(length(moderator_notes) <= 2000),
  reviewed_by text,
  created_at timestamptz not null default now(),
  reviewed_at timestamptz
);
create index if not exists clique_user_reports_queue_idx
  on public.clique_user_reports(status, created_at);
create index if not exists clique_user_reports_reporter_idx
  on public.clique_user_reports(reporter_id, created_at desc);
alter table public.clique_user_reports enable row level security;
revoke all on public.clique_user_reports from public, anon, authenticated;
grant all on public.clique_user_reports to service_role;

-- Safely move legacy report documents out of the broadly readable generic docs table.
-- Invalid/missing UUIDs are discarded as identities, while their report content is retained.
insert into public.clique_user_reports(reporter_id,target_id,room_code,message_excerpt,reason,details,created_at)
select
  case when d.data->>'by' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then (d.data->>'by')::uuid end,
  case when d.data->>'target' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then (d.data->>'target')::uuid end,
  coalesce(nullif(left(d.data->>'room',32),''),'legacy'),
  coalesce(nullif(left(d.data->>'txt',240),''),'[legacy report; no excerpt]'),
  case when d.data->>'reason' in ('harassment','hate','threat','spam','private_information','other') then d.data->>'reason' else 'other' end,
  'Migrated from legacy public report storage.',
  case when d.data->>'ts' ~ '^[0-9]{10,13}$' then to_timestamp((d.data->>'ts')::numeric/1000) else coalesce(to_timestamp(d.ts/1000.0),now()) end
from public.docs d where d.parent='reports'
on conflict do nothing;
delete from public.docs where parent='reports';

create or replace function public.clique_submit_report(
  p_target uuid, p_room text, p_excerpt text, p_reason text, p_details text default ''
) returns uuid
language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare u uuid:=auth.uid(); new_id uuid;
begin
  if u is null then raise exception 'Sign in required'; end if;
  if p_target is null or p_target=u then raise exception 'Invalid reported player'; end if;
  if p_room is null or length(trim(p_room)) not between 1 and 32 then raise exception 'Invalid room'; end if;
  if p_excerpt is null or length(trim(p_excerpt))=0 then raise exception 'Message is required'; end if;
  if p_reason not in ('harassment','hate','threat','spam','private_information','other') then raise exception 'Choose a report reason'; end if;
  if length(coalesce(p_details,''))>500 then raise exception 'Report details are too long'; end if;
  if (select count(*) from public.clique_user_reports
      where reporter_id=u and created_at>now()-interval '10 minutes')>=5 then
    raise exception 'Report limit reached. Try again later';
  end if;
  insert into public.clique_user_reports(reporter_id,target_id,room_code,message_excerpt,reason,details)
  values(u,p_target,left(trim(p_room),32),left(trim(p_excerpt),240),p_reason,left(coalesce(p_details,''),500))
  returning id into new_id;
  return new_id;
end $$;
revoke all on function public.clique_submit_report(uuid,text,text,text,text) from public,anon;
grant execute on function public.clique_submit_report(uuid,text,text,text,text) to authenticated;

create table if not exists public.clique_account_deletion_requests (
  id uuid primary key default gen_random_uuid(),
  user_id uuid,
  status text not null default 'pending' check(status in ('pending','processing','completed','rejected')),
  created_at timestamptz not null default now(),
  completed_at timestamptz,
  moderator_notes text not null default '' check(length(moderator_notes)<=2000)
);
alter table public.clique_account_deletion_requests alter column user_id drop not null;
create unique index if not exists clique_one_open_deletion_request
  on public.clique_account_deletion_requests(user_id) where status in ('pending','processing');
create index if not exists clique_deletion_queue_idx
  on public.clique_account_deletion_requests(status,created_at);
alter table public.clique_account_deletion_requests enable row level security;
revoke all on public.clique_account_deletion_requests from public,anon,authenticated;
grant all on public.clique_account_deletion_requests to service_role;

create or replace function public.clique_request_account_deletion()
returns uuid language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare u uuid:=auth.uid(); req uuid;
begin
  if u is null then raise exception 'Sign in required'; end if;
  insert into public.clique_account_deletion_requests(user_id)
  values(u) on conflict do nothing returning id into req;
  if req is null then
    select id into req from public.clique_account_deletion_requests
      where user_id=u and status in ('pending','processing') limit 1;
  end if;
  if req is null then raise exception 'Could not create deletion request'; end if;
  return req;
end $$;
revoke all on function public.clique_request_account_deletion() from public,anon;
grant execute on function public.clique_request_account_deletion() to authenticated;

-- Keep resolved reports for 7 days after closure, then erase their contents.
-- Pending reports have no reviewed_at timestamp and remain available for review.
create or replace function public.clique_cleanup_closed_reports()
returns bigint language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare n bigint;
begin
  delete from public.clique_user_reports where reviewed_at is not null and reviewed_at < now()-interval '7 days';
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.clique_cleanup_closed_reports() from public,anon,authenticated;

-- Supabase Cron uses pg_cron. This schedules cleanup daily at 03:15 UTC.
create extension if not exists pg_cron;
do $$
declare existing_job bigint;
begin
  select jobid into existing_job from cron.job where jobname='clique-report-retention';
  if existing_job is not null then perform cron.unschedule(existing_job); end if;
  perform cron.schedule('clique-report-retention','15 3 * * *','select public.clique_cleanup_closed_reports();');
end $$;

commit;

-- Moderator queue, run only in Supabase SQL Editor by an authorized operator:
-- select id,created_at,room_code,reporter_id,target_id,reason,message_excerpt,details,status
-- from public.clique_user_reports where status='pending' order by created_at asc;
-- Record each decision and reviewer; never expose this table to the public client.
