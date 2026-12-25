create extension if not exists supabase_vault with schema vault;
create or replace function public.clique_store_gmail_refresh(p_token text) returns void language plpgsql security definer set search_path = pg_catalog, vault as $$
declare sid uuid;
begin
 if p_token is null or length(p_token)<20 then raise exception 'Invalid token'; end if;
 select id into sid from vault.secrets where name='clique_google_refresh_token';
 if sid is null then perform vault.create_secret(p_token,'clique_google_refresh_token'); else perform vault.update_secret(sid,p_token); end if;
end $$;
create or replace function public.clique_get_gmail_refresh() returns text language sql security definer set search_path = pg_catalog, vault as $$ select decrypted_secret from vault.decrypted_secrets where name='clique_google_refresh_token' limit 1 $$;
revoke all on function public.clique_store_gmail_refresh(text), public.clique_get_gmail_refresh() from public,anon,authenticated;
grant execute on function public.clique_store_gmail_refresh(text), public.clique_get_gmail_refresh() to service_role;