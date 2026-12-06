# Clique moderation and account controls

## In the current working build

- Players can report a message from online chat. The client calls `clique_submit_report`; the dedicated report table stores room, reporter ID, target ID, message excerpt, reason, timestamp, and `pending` status. Ordinary clients have no read/update/delete privileges on the report table.
- Reporting immediately hides the reported player's messages for that user and saves the block on that device.
- Settings includes community rules, local data export, and a clear-local-data action.
- The app uses anonymous Supabase identities. There is no email sign-in or identity recovery. The client can submit a private account-deletion request; an authorized owner must process it manually. There is no in-app moderator dashboard or automatic deletion worker.

## Deploy and operate report intake

1. Apply `supabase/moderation-and-privacy.sql` to a staging project, inspect the migration, and confirm the legacy `docs` rows under `parent='reports'` migrate into `clique_user_reports` before being removed from the generic table.
2. Verify an authenticated test user can submit a report through `clique_submit_report` and receives a UUID. Verify another authenticated user cannot select, update, or delete report rows. Verify anonymous/unauthenticated calls fail and the five-per-ten-minute limit works.
3. Before production deploy, back up the project and run this migration during a planned maintenance window. Deploy the updated `www/platform.js` and `www/index.html` at the same time so app and schema agree.
4. Assign a named human moderator. Open Supabase Dashboard → SQL Editor with an owner account and use the read-only queue query at the end of `supabase/moderation-and-privacy.sql`. Do not create a client-facing report list.
5. For each report, inspect available context and update `status`, `moderator_notes`, `reviewed_by`, and `reviewed_at`. Allowed outcomes: `reviewing`, `actioned`, `no_violation`, or `escalated`. Use separate enforcement actions only after verifying the affected user's identity and the policy breach.
6. Routine reports are reviewed weekly. Urgent safety reports have a response target within 24 hours and no later than 48 hours. Before launch, establish and monitor an urgent escalation path for credible threats, child-safety concerns, and imminent danger, and appoint backup coverage so this target can be met.
7. Closed reports are permanently deleted 7 days after `reviewed_at`; the migration schedules daily cleanup at 03:15 UTC through Supabase Cron. Pending reports remain until reviewed. Check Cron job runs monthly and record operational status without exporting report content.

Example moderator decision (run in SQL Editor after review):

```sql
update public.clique_user_reports
set status='no_violation', moderator_notes='Reviewed: no policy breach found.',
    reviewed_by='moderator account name', reviewed_at=now()
where id='REPORT_UUID' and status in ('pending','reviewing');
```

For deletion requests, use the restricted SQL Editor queue:

```sql
select id, created_at, user_id, status
from public.clique_account_deletion_requests
where status in ('pending','processing')
order by created_at asc;
```

Set a request to `processing` while checking billing and league dependencies. After the Auth user is removed and remaining data is checked, set `status='completed'`, `completed_at=now()`, and `user_id=null` for that request row. Store any exception reason in `moderator_notes` without copying more user content than necessary.

## Human review process to operate before public launch

**Owner's proposed cadence:** review routine reports once every week. Urgent safety reports have a response target within 24 hours and no later than 48 hours. A monitored urgent escalation route and backup reviewer must be named and rehearsed before this target is promised publicly.

1. Assign at least one named account owner as the initial moderator and protect the admin account with MFA.
2. Review routine reports once each week. Handle urgent safety reports through the monitored escalation route within 24 hours, and never later than 48 hours. Confirm that coverage and a backup reviewer are available before representing this target as operational.
3. Open the reported room and review the reported excerpt plus surrounding context. Classify it as no violation, warning, temporary mute, room removal, or account restriction.
4. Record the decision, moderator, and timestamp. Restrict access to report records; never expose reports or moderator credentials to ordinary players.
5. Escalate credible threats, child-safety concerns, and imminent danger using a written jurisdiction-specific process. Do not promise confidentiality beyond what the law and your process allow.
6. Remove reports after the published retention window. Keep only the minimum data needed for an appeal or legal obligation.
7. Offer an appeal/support route and log reversals so mistaken enforcement can be corrected.

## Controls needed before broad launch

- Server-enforced moderation actions: timeout, kick, room ban, account suspension, appeal, and staff audit trail.
- Durable blocks enforced by the server, not just local message hiding. Define how blocking affects shared rooms and invitations.
- A moderator interface can be added later; until then the restricted SQL Editor queue is manual and should be limited to named owner/moderator accounts with MFA. Do not grant the service-role key to the client or embed it in the app.
- Server-side message limits and rate limits, stronger multilingual abuse detection, and clear handling for false positives.
- Real account registration/linking and verified deletion of account-associated data if users need account recovery or cross-device controls.
- Verify Supabase RLS and RPC permissions prevent users reading other users' reports or altering enforcement records.
- The owner has instructed that their home address must not be published. Use a suitable business postal address for legal disclosures before launch; the support email is `archangelproductions@gmail.com`, operating country France, and initial age gate 15+. Obtain French legal review for the future 8+ audience and governing-law terms.
- Keep the weekly routine review disclosure accurate; establish monitored urgent coverage and a backup reviewer before claiming the 24-hour/48-hour response target is operational or admitting children.

## Account deletion request processing

The app's request button calls `clique_request_account_deletion()` and creates a private pending row. This is a request queue, not immediate deletion. Process it as follows:

1. Confirm the request is from the currently authenticated anonymous user. Since anonymous identity has no recovery factor, explain that the request cannot be recovered or authenticated after the app data/session is cleared.
2. Check `clique_plus_subscriptions` for an active/past-due Stripe subscription. Cancel it in Stripe first and record confirmation; deleting the Supabase identity alone does not stop Stripe billing.
3. Resolve pending checkout sessions/refunds and any outstanding credits or legal accounting obligations. Preserve only records legally required and minimize/anonymize them where appropriate.
4. Review hosted leagues and other foreign-key references before deletion. Transfer/cancel a hosted league only under an established policy; do not silently delete other players' paid or active league history.
5. Export the minimum audit evidence needed for the deletion log. Delete or anonymize user-linked profiles, chat, league, notification, report, and device-linked server records under the approved retention schedule. For reports retained as safety evidence, null reporter/target UUIDs unless a documented legal hold requires them.
6. Delete the Supabase Auth user through an authenticated server-side admin operation only after all blocking foreign-key and billing issues are resolved. Never use the service-role key in the browser or a client-callable unrestricted SQL function.
7. Verify the Auth user is gone, no non-exempt rows remain linked to the UUID, and billing is canceled. Mark the request completed and set its `user_id` to null. Provide confirmation through a verified support channel if one exists; the anonymous account itself has no email address.
8. If legal retention or active league/billing issues prevent deletion, mark the request processing, retain the minimum necessary information, document the reason and next action, and inform the requester through the available support route.

Never delete `auth.users` directly until a tested deletion migration handles every foreign key and paid entitlement. The current schema contains restrictive league relationships, so a safe, one-click cascade has not been implemented.

## Privacy and account deletion note

“Clear local data” only clears this browser/device. It does not delete Supabase rows. A submitted deletion request is manually processed as above; do not tell a user the account is deleted until the Auth identity, eligible linked data, and billing have been checked. Do not use the service-role key in the browser.
