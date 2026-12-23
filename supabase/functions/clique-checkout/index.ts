import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.45.4";

const url = Deno.env.get("SUPABASE_URL")!;
const anon = Deno.env.get("SUPABASE_ANON_KEY")!;
const key = Deno.env.get("STRIPE_SECRET_KEY") || "";
// Keep league purchases closed until Clique explicitly reopens them.
const PAYMENTS_ENABLED = false;
const stripe = "https://api.stripe.com/v1";
const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type" };
const json = (v: unknown, status = 200) => new Response(JSON.stringify(v), { status, headers: { ...cors, "Content-Type": "application/json" } });

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (!PAYMENTS_ENABLED) return json({ error: "Clique league payments are temporarily paused." }, 503);
  if (!key) return json({ error: "Payments are not configured yet." }, 503);
  const auth = req.headers.get("Authorization") || "";
  if (!auth.startsWith("Bearer ")) return json({ error: "Sign in required." }, 401);
  const userClient = createClient(url, anon, { global: { headers: { Authorization: auth } } });
  const { data: { user }, error } = await userClient.auth.getUser();
  if (error || !user) return json({ error: "Sign in required." }, 401);
  const { data: eligible, error: eligibilityError } = await userClient.rpc("clique_is_verified_account");
  if (eligibilityError || eligible !== true) return json({ error: "A verified Clique account is required to buy league credits or Plus." }, 403);
  const body = await req.json().catch(() => ({}));
  const origin = req.headers.get("origin") || "";
  if (!/^https:\/\//.test(origin) && !/^http:\/\/localhost(?::\d+)?$/.test(origin)) return json({ error: "Use Clique from its secure website to check out." }, 400);
  let returnUrl: URL;
  try { returnUrl = new URL(body.return_url); } catch { return json({ error: "Invalid return address." }, 400); }
  if (returnUrl.origin !== origin) return json({ error: "Checkout must return to the same Clique site." }, 400);
  returnUrl.search = "";
  returnUrl.hash = "";
  const mode = body.mode === "plus" ? "plus" : body.mode === "credits" ? "credits" : "";
  const credits = Number(body.credits);
  if (!mode || (mode === "credits" && ![1, 5, 10].includes(credits))) return json({ error: "Invalid purchase." }, 400);
  let creditReservation: { session_id: string } | null = null;
  const service = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  let plusReserved = false;
  let plusCustomerId = "";
  if (mode === "plus") {
    const cleanup = await service.from("clique_plus_pending").delete().lt("created_at", new Date(Date.now() - 65 * 60 * 1000).toISOString());
    if (cleanup.error) return json({ error: "Could not prepare Plus checkout." }, 500);
    const pending = await service.from("clique_plus_pending").select("user_id").eq("user_id", user.id).maybeSingle();
    if (pending.error) return json({ error: "Could not check Plus checkout status." }, 500);
    if (pending.data) return json({ error: "A Clique Plus checkout is already in progress. Complete it before starting another." }, 409);
    const existing = await service.from("clique_plus_subscriptions").select("stripe_customer_id").eq("user_id", user.id).maybeSingle();
    if (existing.error) return json({ error: "Could not check Plus billing profile." }, 500);
    plusCustomerId = existing.data?.stripe_customer_id || "";
    const current = await userClient.from("clique_plus_subscriptions").select("status,current_period_end").eq("user_id", user.id).maybeSingle();
    if (current.error) return json({ error: "Could not check Plus status." }, 500);
    if (current.data?.status === "active" && current.data.current_period_end && new Date(current.data.current_period_end).getTime() > Date.now()) return json({ error: "Clique Plus is already active." }, 409);
    const reserve = await service.from("clique_plus_pending").insert({ user_id: user.id });
    if (reserve.error) return json({ error: "A Clique Plus checkout is already in progress." }, 409);
    plusReserved = true;
  }
  if (mode === "credits") {
    const reserve = await service.rpc("clique_credit_pending_reserve", { p_user: user.id, p_credits: credits });
    if (reserve.error) return json({ error: reserve.error.message || "Credit wallet limit reached." }, 409);
    creditReservation = { session_id: String(reserve.data || "") };
    if (!creditReservation.session_id.startsWith("pending:")) {
      await service.rpc("clique_credit_pending_release", { p_reservation: creditReservation.session_id });
      return json({ error: "Could not reserve this credit purchase." }, 500);
    }
  }
  const form = new URLSearchParams();
  form.set("mode", mode === "plus" ? "subscription" : "payment");
  form.set("expires_at", String(Math.floor(Date.now() / 1000) + 60 * 60));
  form.set("success_url", `${returnUrl.toString()}?plus=success&session_id={CHECKOUT_SESSION_ID}`);
  form.set("cancel_url", `${returnUrl.toString()}?plus=cancelled`);
  form.set("client_reference_id", user.id);
  form.set("metadata[user_id]", user.id);
  form.set("metadata[purchase_type]", mode === "plus" ? "plus" : "credits");
  form.set("metadata[credits]", mode === "credits" ? String(credits) : "0");
  if (mode === "plus") {
    form.set("line_items[0][price_data][currency]", "usd");
    form.set("line_items[0][price_data][unit_amount]", "500");
    form.set("line_items[0][price_data][recurring][interval]", "month");
    form.set("line_items[0][price_data][product_data][name]", "Clique Plus");
    form.set("subscription_data[metadata][user_id]", user.id);
    form.set("subscription_data[metadata][purchase_type]", "plus");
    if (plusCustomerId) form.set("customer", plusCustomerId);
  } else {
    form.set("line_items[0][price_data][currency]", "usd");
    form.set("line_items[0][price_data][unit_amount]", String(credits * 100));
    form.set("line_items[0][price_data][product_data][name]", `${credits} Clique league credit${credits === 1 ? "" : "s"}`);
    form.set("metadata[purchase_type]", "credits");
    form.set("metadata[credits]", String(credits));
  }
  form.set("line_items[0][quantity]", "1");
  const response = await fetch(`${stripe}/checkout/sessions`, { method: "POST", headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/x-www-form-urlencoded", "Idempotency-Key": crypto.randomUUID() }, body: form });
  const data = await response.json().catch(() => ({}));
  if (!response.ok || !data.url) {
    if (creditReservation) await service.rpc("clique_credit_pending_release", { p_reservation: creditReservation.session_id });
    if (mode === "plus" && plusReserved) await service.from("clique_plus_pending").delete().eq("user_id", user.id);
    return json({ error: data.error?.message || "Could not start checkout." }, 502);
  }
  if (mode === "plus") {
    const linked = await service.from("clique_plus_pending").update({ session_id: data.id }).eq("user_id", user.id).is("session_id", null).select("user_id");
    if (linked.error || !linked.data?.length) {
      await fetch(`${stripe}/checkout/sessions/${encodeURIComponent(data.id)}/expire`, { method: "POST", headers: { Authorization: `Bearer ${key}` } });
      await service.from("clique_plus_pending").delete().eq("user_id", user.id);
      return json({ error: "Could not lock Plus checkout." }, 500);
    }
  }
  if (mode === "credits") {
    const linked = await service.from("clique_credit_pending").update({ session_id: data.id }).eq("session_id", creditReservation!.session_id).eq("user_id", user.id).eq("credits", credits).select("session_id");
    if (linked.error || !linked.data?.length) {
      await fetch(`${stripe}/checkout/sessions/${encodeURIComponent(data.id)}/expire`, { method: "POST", headers: { Authorization: `Bearer ${key}` } });
      await service.rpc("clique_credit_pending_release", { p_reservation: creditReservation!.session_id });
      return json({ error: "Could not lock your credit purchase." }, 500);
    }
  }
  return json({ url: data.url });
});

