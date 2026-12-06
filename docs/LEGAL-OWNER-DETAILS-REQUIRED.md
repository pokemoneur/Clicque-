# Clique legal and support facts required before publication

Do not publish `legal/privacy-policy.md` or `legal/terms.md` as final until the owner completes and verifies every item below. These are factual business details and cannot be safely invented in a draft.

## Owner must provide

- Legal controller name: **Charles Niagne provided**. Confirm that this is the correct legal identity of the person responsible for Clique, or replace it with the registered company name if the company is the controller.
- The owner has instructed that their home address must not be published. A suitable business postal address is still needed for the legal notice before public launch.
- Monitored support/privacy email address. **archangelproductions@gmail.com provided.** Confirm it is monitored and suitable for privacy requests; a domain-owned address is preferable but not required for this draft.
- Operating country/jurisdiction: **France provided**; obtain legal review for governing-law wording.
- Intended minimum age: owner wants **8+**, but the initial release is set to **15+** with a self-declared birth-year screen. This is not verified age assurance. Keep under-15 access disabled until French counsel confirms the approach and parental consent, reasonable verification, and child-safety controls are implemented.
- Review cadence: **routine reports weekly; urgent safety response target within 24 hours and no later than 48 hours**. Establish continuous monitoring, an urgent escalation process, and backup coverage before promising that target to users.

## What users report

The report button is attached to a specific online chat message. It submits the reported player's account ID, reporter account ID, room code, the selected reason (harassment, hate, threat, spam, private information, or other), a message excerpt capped at 240 characters, optional details capped at 500 characters, and the submission time. Reports cover harassment, hate, threats, spam, or sharing private information; they are not for ordinary disagreement or a vote someone dislikes. A report immediately hides that player's messages for the reporter on that device. The owner intends to review routine reports once weekly. The owner sees reports in the restricted Supabase review queue, not in an in-app moderator screen.

## Owner must verify against live configuration

- Website host, Supabase region and log retention, Anthropic processing terms, Stripe payment processing, any analytics/ads SDKs, and app-store services.
- Whether the approximately 24-hour room cleanup is enabled and monitored.
- Whether the `clique-report-retention` Cron job is installed and succeeding daily; closed report contents are scheduled for permanent deletion 7 days after review. Pending reports remain until reviewed.
- Whether report RLS and function grants work as intended in staging and production.
- Account-deletion handling for Stripe subscriptions, credits, hosted/active leagues, foreign keys, chat, logs, reports, and legally required records.
- Whether there is a verified channel for confirming anonymous-account deletion requests. Anonymous users have no email identity unless they link one.

## Release status

The repository contains a draft disclosure and a Supabase migration for private reports and deletion requests. Those server controls are not live merely because the files exist: the migration must be reviewed, staged, tested, and applied, then the app files deployed. Establish monitored urgent reporting and backup coverage before advertising the 24-hour/48-hour response target. A business postal address and French legal review, plus age-8 child-safety/parental-consent design, remain launch blockers.
