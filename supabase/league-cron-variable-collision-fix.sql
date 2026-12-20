-- Fix the beta league scheduler's PL/pgSQL record variable collision.
-- The variable named m shadowed SQL aliases named m in clique_league_advance,
-- causing every scheduled job run to fail before opening Round 1.
do $repair$
declare fn text;
begin
  select pg_get_functiondef('public.clique_league_advance()'::regprocedure) into fn;
  fn := replace(fn, 'm record;', 'refund_member record;');
  fn := replace(fn, 'for m in', 'for refund_member in');
  fn := replace(fn, 'values(m.user_id,1,''league_cancel_refund'',''league_cancel_refund:''||r.id::text||'':''||m.user_id::text)',
                     'values(refund_member.user_id,1,''league_cancel_refund'',''league_cancel_refund:''||r.id::text||'':''||refund_member.user_id::text)');
  fn := replace(fn, 'values(m.user_id,1,now())', 'values(refund_member.user_id,1,now())');
  execute fn;
end
$repair$;
