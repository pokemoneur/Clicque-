# Clique PWA launch checklist

Status reviewed against the repository on 9 November 2026. “In repository” means the project contains the relevant scaffold or code; it does not mean it has been verified on a live phone or account.

## What is already in the repository

- [x] Product identity draft aligned: CLIQUE: Social Elimination, short listing copy, promise, and solo-first release scope.
- [x] Supplied glossy Q icon installed as the 1024px master and PWA launcher icon set.
- [x] Replaced placeholder Capacitor app ID with `com.clicque.game`; replace with an owned-domain ID if desired before creating native projects.
- [ ] Choose a support email and a domain you control before store submission.
- [ ] Configure the requested league notification sender `archangelproductions0@gmail.com` with an email provider that verifies the sender and supports scheduled delivery; test delivery, unsubscribe/preferences, and bounce handling before enabling reminders.
- [x] Web game, responsive layout, web manifest, service worker, and app icons.
- [x] Capacitor configuration and iOS/Android dependencies for a later native wrapper.
- [x] GitHub Actions workflow that publishes the www/ folder to GitHub Pages.
- [x] Supabase client adapter and server-side AI function scaffolds.
- [x] Earlier requested dialogue improvements: more responsive AI conversation and a warmer end-of-game exchange.
- [x] Added a clearer, staged round reveal, a short pause before elimination names appear, and concise round-specific dialogue guidance.
- [x] Fixed missing Killcard title/description translations and prevented the forced Killcard from returning later in the same game.
- [x] Added a single-player Ready button for eliminated spectators and gated developer controls behind the existing server passcode.
- [x] Corrected the animated intro and online room headings to spell CLIQUE consistently.
- [x] Added online Ready controls for every real participant, including eliminated spectators; AI seats follow once every real player is ready.
- [ ] Live PWA installation and update behavior verified on current iOS Safari and Android Chrome devices.
- [ ] Online multiplayer verified against the currently deployed Supabase project.

## I can complete in the project

- [x] Inspect the existing PWA, hosting workflow, Supabase integration, and repository notes.
- [x] Document multiplayer backend gaps and correct setup guidance so the existing SQL is not presented as launch-ready.
- [ ] Implement and review the missing room procedures and access policies after confirming expected behavior against the actual deployed Supabase project.
- [ ] Improve room recovery, abuse prevention, reporting/blocking, privacy disclosures, and accessibility in code and project documentation.
- [x] Add starter online-chat report/block controls, local data export/clear, community guidance, and moderation operating notes. These are working-copy changes and do not provide staffed review or server-side account deletion.
- [x] Add a private-report/deletion-request SQL migration, a manual moderation/deletion runbook, and draft privacy disclosures. Production behavior still depends on reviewed migration deployment, Cron verification, owner contact details, and an assigned moderator.
- [x] Prepare an initial low-cost marketing pilot plan, draft video scripts, budget ranges, and outcome metrics in [MARKETING-LAUNCH-PLAN.md](MARKETING-LAUNCH-PLAN.md).
- [ ] Prepare store listing drafts, privacy/terms drafts, icon assets, and Capacitor project changes.
- [ ] Help diagnose failures from build logs, store review feedback, or a user-provided test report.

## You need to do or provide

- [ ] Confirm which Supabase project is the real one and whether it already contains deployed room procedures or policies not checked into this repository.
- [ ] Create/manage hosting, Supabase, Apple Developer, and Google Play accounts; keep account passwords and private keys out of chat and the repository.
- [ ] Rotate any provider credential that has ever been committed or shared, then store the replacement only in the provider's secret manager. Do not reuse a leaked credential.
- [ ] Add the public Supabase project URL and anon client key to the correct web configuration. These client values are visible to users; protect data with server rules.
- [ ] Confirm controller identity and obtain a business postal address for the legal notice; the owner has instructed that their home address must not be published. Support email `archangelproductions@gmail.com`, future 8+ goal, initial 15+ self-declared age gate, weekly routine report review, and urgent response target within 24 hours (no later than 48 hours) have been recorded. Establish monitored urgent escalation and backup coverage; parental consent/age assurance for future under-15 access and French legal review remain unresolved.
- [ ] Test installation, offline behavior, invites, and complete games on real iPhone and Android devices and different network conditions.
- [ ] Before enabling optional voice publicly, apply and verify `supabase/voice-chat.sql`, configure a TURN relay for restrictive networks, add voice-participant report/block handling, and test mic permission, mute/leave, and native Capacitor permissions on real devices.
- [ ] For native builds, provide access to a Mac with Xcode for iOS and a computer with Android Studio for Android. Sign, upload, complete store forms, and respond to review through your own developer accounts.
- [ ] Review and approve public changes before release, especially database policies, account/payment behavior, and legal claims.

## Stop before public multiplayer

- [ ] Add SQL definitions for clicque_room_join, clicque_room_heartbeat, clicque_room_leave, and clicque_room_start. The client invokes these names, but maintained supabase/ source does not define them.
- [ ] Replace broad docs row-level security policies. The current select policy exposes every document to every signed-in user, and the insert policy allows broad room-path writes. Enforce membership, private-room checks, host permissions, and safe field validation on the server.
- [ ] Verify private room codes and contents cannot be read by non-members, room state cannot be forged by participants, and rate limits prevent spam and cost abuse.
- [ ] Check any existing Supabase deployment before changing its schema. Keep a backup and apply reviewed migrations in a staging project first.
- [ ] Decide what happens when a host disconnects. The current game host runs the game; closing the host app ends the session.
- [ ] Apply and verify `supabase/moderation-and-privacy.sql` in staging and production, verify report access denials and Cron cleanup, assign human reviewers, publish contact/age/controller facts, and process account-deletion requests safely around Stripe and league data before inviting the public.

## Release sequence

1. Secure and complete the backend in a staging Supabase project.
2. Run a private pilot with invited groups; record failures, room completion, return play, reports, and AI/backend cost per game.
3. Publish the PWA from GitHub Pages or another host; confirm the live URL, install steps, and service-worker updates.
4. Add one optional, fair revenue experiment only after players return. Keep the core game playable for free and account for payment fees, taxes, refunds, AI costs, and support.
5. Package the proven experience with Capacitor, test on physical devices, prepare store materials and billing, then submit from your own Apple and Google developer accounts.

## Lowest-cost app launch path

- [ ] Launch the PWA first from GitHub Pages or another free static host. Publish the URL and let users install it from their browser; this avoids store enrollment fees while you validate the game.
- [ ] Add a clear “Install Clique” guide for iPhone and Android and verify the current install flow on physical devices.
- [ ] Keep hosting, Supabase, email, AI, and payment costs within free tiers during a small invite-only beta; set provider spend limits and alerts before opening registration.
- [ ] If store distribution is needed, wrap the existing web app with the already-configured Capacitor project and submit using your own developer accounts. Apple enrollment is currently US$99 per year; Google Play Console registration is currently a one-time US$25 fee. Store review, device access, signing, taxes, and any paid services can still add cost.
- [ ] Avoid paid store publishing until the private beta has stable sign-in, room recovery, moderation, deletion, privacy information, and a tested release build.

## Completion evidence to collect

- Live PWA URL and successful install screenshots from iOS and Android.
- Supabase migration/version record and confirmation that room procedures and restrictive policies are deployed.
- Results from two-device multiplayer sessions, including disconnect/rejoin and private-room access checks.
- Store build identifiers, signing/upload status, privacy disclosures, support URL, and review outcome for each store.
- A simple dashboard for player return rates, completed games, room failures, reports, AI spend, and revenue after variable costs.

