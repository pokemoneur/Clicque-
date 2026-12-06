import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.45.4";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const stripeKey = Deno.env.get("STRIPE_SECRET_KEY") || "";
const webhookSecret = Deno.env.get("STRIPE_WEBHOOK_SECRET") || "";

async function signatureOK(payload: string, header: string) {
  const entries = header.split(",").map((part) => part.trim().split("="));
  const timestamp = entries.find(([k]) => k === "t")?.[1];
  const signatures = entries.filter(([k]) => k === "v1").map(([, v]) => v);
  if (!timestamp || Math.abs(Date.now() / 1000 - Number(timestamp)) > 300) return false;
  const cryptoKey = await crypto.subtle.importKey("raw", new TextEncoder().encode(webhookSecret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const digest = new Uint8Array(await crypto.subtle.sign("HMAC", cryptoKey, new TextEncoder().encode(`${timestamp}.${payload}`)));
  const expected = [...digest].map((x) => x.toString(16).padStart(2, "0")).join("");
  return signatures.some((value) => value.length === expected.length && [...value].reduce((n, c, i) => n | (c.charCodeAt(0) ^ expected.charCodeAt(i)), 0) === 0);
}

async function subscription(id: string) {
  const r = await fetch(`https://api.stripe.com/v1/subscriptions/${encodeURIComponent(id)}`, { headers: { Authorization: `Bearer ${stripeKey}` } });
  if (!r.ok) throw new Error("Could not retrieve Stripe subscription");
  return await r.json();
}

serve(async (req) => {
  if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });
  if (!webhookSecret || !stripeKey) return new Response("Webhook is not configured", { status: 503 });
  const payload = await req.text();
  if (!await signatureOK(payload, req.headers.get("stripe-signature") || "")) return new Response("Invalid signature", { status: 400 });
  const event = JSON.parse(payload);
  if (!event.id || typeof event.type !== "string") return new Response("Invalid event", { status: 400 });
  const { data: inserted, error: insertError } = await sb.from("clique_stripe_events").insert({ event_id: event.id }).select("event_id").maybeSingle();
  if (insertError?.code === "23505") return new Response("Already processed", { status: 200 });
  if (insertError) return new Response("Could not record event", { status: 500 });
  try {
    if (event.type === "checkout.session.completed") {
      const session = event.data.object;
      const userId = session.metadata?.user_id || session.client_reference_id;
      if (!userId) throw new Error("Missing user metadata");
      if (session.mode === "payment" && session.metadata?.purchase_type === "credits") {
        if (session.payment_status !== "paid") throw new Error("Credit checkout is not paid");
        const credits = Number(session.metadata.credits);
        if (![1, 5, 10].includes(credits)) throw new Error("Invalid credit quantity");
        const { data: reservation, error: reserveError } = await sb.from("clique_credit_pending").select("credits,user_id").eq("session_id", session.id).maybeSingle();
        if (reserveError || !reservation || reservation.user_id !== userId || reservation.credits !== credits) throw new Error("Credit purchase reservation is missing");
        const { data: prior } = await sb.from("clique_credit_ledger").select("id").eq("reference", session.id).maybeSingle();
        if (prior) { await sb.from("clique_credit_pending").delete().eq("session_id", session.id); return new Response("ok", { status: 200 }); }
        const { error } = await sb.rpc("clique_credit_purchase", { p_user: userId, p_credits: credits, p_reference: session.id });
        if (error) throw error;
        await sb.from("clique_credit_pending").delete().eq("session_id", session.id);
      } else if (session.mode === "subscription" && session.subscription && session.payment_status === "paid") {
        const sub = await subscription(session.subscription);
        const { error: linkError } = await sb.from("clique_plus_pending").update({ session_id: session.id }).eq("user_id", userId).is("session_id", null);
        if (linkError) throw linkError;
        const { data: pending } = await sb.from("clique_plus_pending").select("session_id").eq("user_id", userId).maybeSingle();
        if (!pending || pending.session_id !== session.id) return new Response("Plus checkout already processed", { status: 200 });
        const status = sub.status === "active" || sub.status === "trialing" ? "active" : sub.status === "past_due" ? "past_due" : "inactive";
        const { error } = await sb.from("clique_plus_subscriptions").upsert({ user_id: userId, stripe_customer_id: session.customer, stripe_subscription_id: sub.id, status, current_period_end: new Date(sub.current_period_end * 1000).toISOString(), updated_at: new Date().toISOString() });
        if (error) throw error;
        await sb.from("clique_plus_pending").delete().eq("user_id", userId);
        await sb.from("clique_league_notifications").insert({ user_id: userId, kind: "plus_started", body: status === "active" ? "Clique Plus is active. You can use up to five active league slots." : "Your Clique Plus payment needs attention." });
      }
    } else if (event.type === "customer.subscription.updated" || event.type === "customer.subscription.deleted") {
      const sub = event.data.object;
      const { data: existing } = await sb.from("clique_plus_subscriptions").select("user_id").eq("stripe_subscription_id", sub.id).maybeSingle();
      const userId = existing?.user_id || sub.metadata?.user_id;
      if (userId && !String(sub.status || "").startsWith("incomplete")) {
        const state = event.type === "customer.subscription.deleted" ? "canceled" : sub.status === "active" || sub.status === "trialing" ? "active" : sub.status === "past_due" ? "past_due" : "inactive";
        const { error } = await sb.from("clique_plus_subscriptions").upsert({ user_id: userId, stripe_customer_id: sub.customer, stripe_subscription_id: sub.id, status: state, current_period_end: new Date(sub.current_period_end * 1000).toISOString(), updated_at: new Date().toISOString() });
        if (error) throw error;
      }
    }
    return new Response("ok", { status: 200 });
  } catch (error) {
    await sb.from("clique_stripe_events").delete().eq("event_id", event.id);
    return new Response(String(error?.message || "Webhook processing failed"), { status: 500 });
  }
});
