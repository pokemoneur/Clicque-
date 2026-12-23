// Private Clique developer dashboard and AI provider configuration.
// Dashboard reads and moderation actions require both the developer passcode
// and a signed-in session for the allow-listed developer account.
// Deploy: supabase functions deploy admin-config
// Secret: supabase secrets set DEV_PASSCODE=<private passcode>
import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient, type User } from "https://esm.sh/@supabase/supabase-js@2.45.4";
import { buildRequest, parseResponse, mergeConfig, status, safeEqual } from "../_shared/provider.mjs";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const PASS = Deno.env.get("DEV_PASSCODE") || "";
const ADMIN_EMAIL = "charlesniagnebiz@gmail.com";
const tries = new Map<string, number[]>();
const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type" };
const json = (body: unknown, statusCode = 200) => new Response(JSON.stringify(body), { status: statusCode, headers: { ...cors, "Content-Type": "application/json" } });
const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms));
const fail = (message: string, statusCode = 400) => json({ ok: false, error: message }, statusCode);

async function allUsers() {
  const users: User[] = [];
  for (let page = 1; page <= 100; page++) {
    const { data, error } = await sb.auth.admin.listUsers({ page, perPage: 1000 });
    if (error) throw error;
    users.push(...data.users);
    if (data.users.length < 1000) break;
  }
  return users;
}
const userView = (u: User) => ({
  id: u.id,
  email: u.email || "",
  created_at: u.created_at,
  last_sign_in_at: u.last_sign_in_at,
  email_confirmed_at: u.email_confirmed_at,
  anonymous: Boolean((u as User & { is_anonymous?: boolean }).is_anonymous),
  banned_until: u.banned_until,
  display_name: String(u.user_metadata?.display_name || u.user_metadata?.name || "").slice(0, 80),
});

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (!PASS) return fail("DEV_PASSCODE is not set on the server", 500);

  const authorization = req.headers.get("authorization") || "";
  const token = authorization.replace(/^Bearer\s+/i, "");
  if (!token) return fail("Sign in with the developer account first", 401);
  const { data: authData, error: authError } = await sb.auth.getUser(token);
  const actor = authData.user;
  if (authError || !actor || actor.email?.toLowerCase() !== ADMIN_EMAIL) return fail("Developer account required", 403);

  const who = req.headers.get("x-forwarded-for") || actor.id;
  const now = Date.now();
  const recent = (tries.get(who) || []).filter((time) => now - time < 600_000);
  if (recent.length >= 8) return fail("Too many tries", 429);
  tries.set(who, [...recent, now]);

  const body = await req.json().catch(() => ({}));
  if (!safeEqual(body.passcode || "", PASS)) { await sleep(500); return fail("Wrong passcode", 403); }
  tries.delete(who);

  const { data: cfgRow, error: cfgError } = await sb.from("dev_config").select("data").eq("id", "ai").maybeSingle();
  if (cfgError) return fail("Developer configuration is unavailable", 500);
  const old = cfgRow?.data || {};

  if (body.action === "status") return json({ ok: true, status: status(old), admin: actor.email });
  if (body.action === "clear") {
    const { error } = await sb.from("dev_config").upsert({ id: "ai", data: { ...old, key: "" }, updated_at: new Date().toISOString() });
    if (error) return fail("Could not remove the stored provider key", 500);
    return json({ ok: true, msg: "Key removed.", status: status({ ...old, key: "" }) });
  }
  if (body.action === "set" || body.action === "test") {
    const m = mergeConfig(old, body);
    if (!m.ok) return fail(m.error, 400);
    if (body.action === "set") {
      const { error } = await sb.from("dev_config").upsert({ id: "ai", data: m.data, updated_at: new Date().toISOString() });
      if (error) return fail("Could not save provider settings", 500);
      return json({ ok: true, msg: "Saved.", status: status(m.data) });
    }
    if (!m.data.key) return fail("No key stored yet", 400);
    try {
      const request = buildRequest(m.data, "Reply with exactly this JSON and nothing else: [{\"ok\":true}]", 40);
      const response = await fetch(request.url, { method: "POST", headers: request.headers, body: JSON.stringify(request.body) });
      if (!response.ok) return fail("Provider answered " + response.status, 502);
      const text = parseResponse(m.data.provider, await response.json());
      return json({ ok: true, msg: "Test OK: " + text.slice(0, 60), status: status(m.data) });
    } catch { return fail("Provider unreachable", 502); }
  }

  if (body.action === "dashboard" || body.action === "accounts") {
    try {
      const users = await allUsers();
      const shaped = users.map(userView);
      if (body.action === "accounts") {
        const query = String(body.query || "").trim().toLowerCase();
        const filtered = query ? shaped.filter((u) => u.email.toLowerCase().includes(query) || u.id.includes(query) || u.display_name.toLowerCase().includes(query)) : shaped;
        return json({ ok: true, accounts: filtered, total: shaped.length });
      }
      const cutoff = (hours: number) => Date.now() - hours * 3_600_000;
      const active = (hours: number) => shaped.filter((u) => u.last_sign_in_at && Date.parse(u.last_sign_in_at) >= cutoff(hours)).length;
      const [allLeagues, activeLeagues, recruitingLeagues, pendingReports, pendingDeletions] = await Promise.all([
        sb.from("clique_leagues").select("id", { count: "exact", head: true }),
        sb.from("clique_leagues").select("id", { count: "exact", head: true }).eq("status", "active"),
        sb.from("clique_leagues").select("id", { count: "exact", head: true }).eq("status", "recruiting"),
        sb.from("clique_user_reports").select("id", { count: "exact", head: true }).eq("status", "pending"),
        sb.from("clique_account_deletion_requests").select("id", { count: "exact", head: true }).eq("status", "pending"),
      ]);
      const recentCreated = shaped.filter((u) => Date.parse(u.created_at) >= cutoff(24)).length;
      return json({ ok: true, admin: actor.email, accounts: { total: shaped.length, verified: shaped.filter((u) => Boolean(u.email_confirmed_at) && !u.anonymous).length, guests: shaped.filter((u) => u.anonymous).length, active24h: active(24), active7d: active(168), active30d: active(720), created24h: recentCreated }, leagues: { total: allLeagues.count ?? null, active: activeLeagues.count ?? null, recruiting: recruitingLeagues.count ?? null }, moderation: { pendingReports: pendingReports.count ?? null, pendingDeletions: pendingDeletions.count ?? null }, payments: { paused: true, note: "League payments and credit purchases are paused; no revenue is being collected." } });
    } catch { return fail("Could not load account overview. Check Auth admin access and database migrations.", 500); }
  }

  if (body.action === "leagues") {
    const { data, error } = await sb.from("clique_leagues").select("id,title,visibility,mode,duration_days,status,max_players,current_round,created_at,recruit_deadline,starts_at,ends_at,host_id").order("created_at", { ascending: false }).limit(500);
    if (error) return fail("Could not load league records", 500);
    const { data: members, error: memberError } = await sb.from("clique_league_members").select("league_id,state").limit(10000);
    if (memberError) return fail("Could not load league participation counts", 500);
    const users = await allUsers();
    const emailById = new Map(users.map((u) => [u.id, u.email || ""]));
    const counts = new Map<string, Record<string, number>>();
    for (const member of members || []) { const c = counts.get(member.league_id) || {}; c[member.state] = (c[member.state] || 0) + 1; counts.set(member.league_id, c); }
    return json({ ok: true, leagues: (data || []).map((league) => ({ ...league, host_email: emailById.get(league.host_id) || "unknown", members: counts.get(league.id) || {} })) });
  }

  if (body.action === "reports") {
    const { data, error } = await sb.from("clique_user_reports").select("id,reporter_id,target_id,room_code,message_excerpt,reason,details,status,moderator_notes,reviewed_by,created_at,reviewed_at").order("created_at", { ascending: false }).limit(300);
    if (error) return fail("Could not load private report queue", 500);
    const users = await allUsers();
    const emailById = new Map(users.map((u) => [u.id, u.email || ""]));
    return json({ ok: true, reports: (data || []).map((r) => ({ ...r, reporter_email: emailById.get(r.reporter_id) || "unknown", target_email: emailById.get(r.target_id) || "unknown" })) });
  }
  if (body.action === "review_report") {
    const allowed = ["pending", "reviewing", "actioned", "no_violation", "escalated"];
    const nextStatus = String(body.status || "");
    const notes = String(body.notes || "").slice(0, 2000);
    if (!allowed.includes(nextStatus)) return fail("Choose a valid report status");
    const { data, error } = await sb.from("clique_user_reports").update({ status: nextStatus, moderator_notes: notes, reviewed_by: actor.email, reviewed_at: nextStatus === "pending" || nextStatus === "reviewing" ? null : new Date().toISOString() }).eq("id", body.id).select("id").maybeSingle();
    if (error || !data) return fail("Could not save report review", 500);
    return json({ ok: true, msg: "Report review saved." });
  }
  if (body.action === "deletions") {
    const { data, error } = await sb.from("clique_account_deletion_requests").select("id,user_id,status,created_at,completed_at,moderator_notes").order("created_at", { ascending: false }).limit(300);
    if (error) return fail("Could not load deletion request queue", 500);
    const users = await allUsers();
    const emailById = new Map(users.map((u) => [u.id, u.email || ""]));
    return json({ ok: true, requests: (data || []).map((r) => ({ ...r, email: r.user_id ? emailById.get(r.user_id) || "account no longer exists" : "identity unavailable" })) });
  }
  if (body.action === "review_deletion") {
    const allowed = ["pending", "processing", "completed", "rejected"];
    const nextStatus = String(body.status || "");
    if (!allowed.includes(nextStatus)) return fail("Choose a valid request status");
    const fields = { status: nextStatus, moderator_notes: String(body.notes || "").slice(0, 2000), completed_at: nextStatus === "completed" ? new Date().toISOString() : null };
    const { data, error } = await sb.from("clique_account_deletion_requests").update(fields).eq("id", body.id).select("id").maybeSingle();
    if (error || !data) return fail("Could not save deletion request", 500);
    return json({ ok: true, msg: "Deletion request status saved. Completing the request here does not delete the Auth user; finish that separately in Supabase Auth." });
  }
  if (body.action === "account_action") {
    if (!body.id || !["suspend", "restore"].includes(String(body.operation))) return fail("Choose a valid account action");
    const banDuration = body.operation === "suspend" ? "876000h" : "none";
    const { data, error } = await sb.auth.admin.updateUserById(String(body.id), { ban_duration: banDuration });
    if (error || !data.user) return fail("Could not update account status", 500);
    return json({ ok: true, msg: body.operation === "suspend" ? "Account suspended; you can restore it later." : "Account restored." });
  }
  return fail("Unknown developer action");
});

