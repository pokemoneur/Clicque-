# Clique Plus and Leagues setup

## Deploy the league database

Run `supabase/schema.sql` first if this project is new, then run `supabase/leagues.sql` in the Supabase SQL Editor. The league migration creates league-only tables and RPCs. It does not change `docs`, existing room RPCs, or developer configuration.

## Configure accounts and league eligibility

In Supabase Authentication settings, enable the Email provider, require email confirmation, enable anonymous sign-ins for guest play, and enable manual identity linking so guests can convert their anonymous account without losing its user ID. Add the deployed site URL and `https://pokemoneur.github.io/Clicque-/*` to the allowed redirect URLs (also add the custom domain if you use it). Set the email confirmation template to use Supabase's confirmation link.

The current `supabase/leagues.sql` requires a confirmed email, a password, and the account's age-attestation flag for league and wallet RPCs. After updating this file, run the complete `supabase/leagues.sql` in the Supabase SQL Editor so the database restrictions apply. Deploy the updated checkout function as described below; it checks the same eligibility function before starting payment. Guest play and regular rooms remain available without a member account.

The app validates date of birth locally and sends only an age-attestation flag to Supabase. It does not transmit or retain the entered date of birth. Users verify their email first, then set their password.

## Configure Stripe

1. In Supabase, set function secrets:

   ```sh
   supabase secrets set STRIPE_SECRET_KEY=sk_live_... STRIPE_WEBHOOK_SECRET=whsec_...
   ```

2. Deploy both functions:

   ```sh
   supabase functions deploy clique-checkout
   supabase functions deploy clique-stripe-webhook --no-verify-jwt
   ```

   Keep the default JWT verification enabled for `clique-checkout`; only the Stripe webhook is public and verifies Stripe's own signature.

3. In Stripe, add a webhook endpoint at `https://YOUR_PROJECT_REF.supabase.co/functions/v1/clique-stripe-webhook` for:
   - `checkout.session.completed`
   - `customer.subscription.updated`
   - `customer.subscription.deleted`

   Save the webhook signing secret as `STRIPE_WEBHOOK_SECRET` in Supabase.

Checkout is priced server-side: Clique Plus is USD $5/month and includes up to 10 active leagues. Every player may have up to 10 active leagues. League credits cost USD $1 each; available packs are 1, 5, and 10 credits. The game client never receives the Stripe secret key.

## Round scheduler

League rounds and recruitment deadlines need the database scheduler to run once a minute. Enable `pg_cron`, then schedule the SQL below as the database owner from Supabase Cron. Never put a database or service-role key in the static app.

```sql
select cron.schedule(
  'clique-league-rounds',
  '* * * * *',
  'select public.clique_league_advance()'
);
```

The scheduler automatically starts leagues with at least two players after the one-hour recruitment period, cancels smaller groups, opens one round each day at the same hour for that league, scores due rounds, applies automatic choices for missed ballots, and publishes standings notices. If instead you invoke the scheduler over HTTP with `pg_net`, keep its service-role key in Vault and send it in a secured authorization header.

## Notifications

The app stores invite, start, reminder, outcome, and final standings notices in the league database. While Clique is open, it checks for due notices every 30 seconds; browser notifications require permission, otherwise an in-app alert is shown. Reliable alerts while the site is closed require a push subscription service and its VAPID credentials; that service is not configured in this project.

## First-release boundaries

This implementation provides league recruitment, member status, chat, daily voting, scoring, forfeits, and standings as a league workflow. It does not yet launch or synchronize a full existing Clique party-game session for each league round. Round automation and reminders also require the scheduler above, and push while the app is closed is not included.
