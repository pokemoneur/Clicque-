-- Allow any active league member to start the currently due round.
-- The original daily opens_at/deadline schedule remains authoritative; this
-- button can open a due round early if the scheduler has not run yet.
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

revoke all on function public.clique_league_open_round(uuid) from public,anon,authenticated;
grant execute on function public.clique_league_open_round(uuid) to authenticated;
