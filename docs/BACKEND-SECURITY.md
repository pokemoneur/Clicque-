# Backend security and routine checks

## Admin and secrets

- The `admin-config` Edge Function checks the verified Supabase session email against the owner allow-list and also checks the server-side `DEV_PASSCODE`. Account data, moderation data, and account actions stay inside the Edge Function.
- AI and Stripe credentials are read from Supabase Edge Function secrets or the private `dev_config` table. The browser only has the public Supabase URL and public anon key; those are not service-role credentials and depend on RLS for safety.
- Never commit `DEV_PASSCODE`, service-role/secret API keys, Stripe secret keys, AI provider keys, or private-key files. Rotate any credential if a real value is ever committed or shared.
- The public GitHub repository has GitHub secret scanning. The `Backend security audit` workflow also scans source on pushes and pull requests, then runs weekly. A failed workflow is visible in GitHub Actions; enable GitHub email notifications for failed workflow runs in the account notification settings.

## Access-policy finding and remediation

The live Supabase policy audit found that `public.docs` allowed `SELECT` with `true` for every authenticated account and allowed inserts under any `rooms%` parent. Room details, chat, votes, and live state therefore were not isolated to room members. The admin settings table and report/deletion tables had restricted policies, and the league tables were member-scoped.

`supabase/room-security.sql` changes this by allowing room-document reads only to the creator or an authenticated room member, preventing clients from inserting their own membership rows, and adding safe room-list/preview RPCs that omit access codes. The room browser client now uses those RPCs. **Apply this migration to the live Supabase project before publishing the matching room client files.** Until then, the room data exposure is still present in production.

The live room join, leave, start, and heartbeat RPCs were confirmed to be `SECURITY DEFINER`. Their definitions are maintained in the Supabase project but are missing from this repository; add them to version control so future changes can be reviewed and reproduced.

## Monitoring routine

1. Check **GitHub → Actions → Backend security audit** after changes and once a week. Investigate failures before publishing further changes.
2. Check **Supabase → Edge Functions → Logs** for `admin-config`, `chat-ai`, and the checkout/webhook functions for unexpected 401/403/429/5xx increases.
3. Check Supabase project usage and database logs weekly for unusual request volume, storage growth, or repeated failures.
4. Keep league payments disabled until payment provider settings, reconciliation, refunds, and support are ready.

The room-security migration was applied to the live Supabase project before the matching client was published. The current automated workflow scans repository source and checks access-control invariants. It does not send an email alert on a Supabase runtime spike; use the Supabase dashboard’s available usage/log alerts if enabled on the project plan, and keep the weekly review until those alerts are configured.

