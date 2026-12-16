# CLIQUE Privacy Policy (draft; owner details and live configuration must be verified)

_Draft updated: 16 December 2026. Service name: Clique. Data controller: **Charles Niagne**. Privacy/support: **archangelproductions@gmail.com**. A postal contact address is intentionally omitted pending a suitable business address._

## What we collect
- **Nickname and avatar** you choose. A photo avatar stays on your device and is not uploaded.
- **Optional online voice chat:** only in rooms whose host enabled voice, and only after you choose Join voice and grant microphone permission. Live audio is sent to other opted-in room participants using WebRTC. Clique does not record or store voice audio. Supabase Realtime carries temporary connection-signaling data (offers, answers, and network candidates), not the audio conversation. You can mute your microphone or leave voice at any time. Apply `supabase/voice-chat.sql` for member-only signaling access before enabling this feature in a public deployment.
- **Gameplay and chat data** in online rooms: your messages, votes and room activity. Rooms are deleted automatically after about 24 hours.
- **League data** when you join leagues: league membership, display name/avatar, decisions, standings, league chat, and notifications. League data is retained for the league's duration and may remain in logs or legally required billing records afterward; confirm and configure specific cleanup periods before launch.
- **Account ID and email** for players who choose a free account. Supabase stores the email, password credential, email-verification state, and a self-declared age-confirmation flag. A pending signup email may be stored on the device so verification can be resumed; clearing local app data removes it. Guests keep an anonymous account ID and do not provide an email. The date of birth is checked in the browser and is not sent to Clique or stored. Passwords are handled by Supabase Auth and are not readable by Clique.
- **Reports** you send about other players (the reported message, reason, player ID, room, and report status). Blocking is stored locally on the reporting device.
- **Connection and service logs:** Supabase and the website host may process connection metadata (which can include IP address, timestamps, and browser/device details) to operate and secure the service. Confirm the actual hosting, log fields, and retention in each provider's settings before publication. The game itself does not currently have a dedicated crash analytics SDK.

## How we use it
To run online games, show room chat to room participants, operate leagues, process payments, receive player reports, maintain the service, and respond to privacy or support requests. Routine reports are reviewed weekly. Urgent safety reports have a response target within 24 hours and no later than 48 hours. This target requires continuous monitoring and a backup reviewer to be in place before it is advertised as a live commitment. Report rows are intended to be readable only by authorized service operators, not ordinary players. Report intake and account deletion requests require the SQL migration `supabase/moderation-and-privacy.sql` to be deployed; until deployment is verified, do not claim those server-side controls are live.

## AI-written characters
In games where AI dialogue is enabled, recent game chat and game context are sent through our server to Anthropic's Claude model to generate character dialogue. The request may include player display names and game events; do not enter sensitive personal information in chat. You can turn AI dialogue off in Settings. Verify current provider retention and regional processing terms before launch.

## On-device learning
If you leave "Characters learn from my play" on, the game keeps a small summary of your style on your device (for example common words and tactics). Part of it is included in the AI chat requests described above. You can switch it off or delete it in Settings.

## Returning cast
By default, the AI contestants and what they remember about you and each other (relationships, voting history) are saved on your device so the next game continues the story. You can switch this off or delete it in Settings.

## Who receives data
Supabase (authentication, database, and Edge Functions), Anthropic (AI dialogue), the configured website host, and Stripe (checkout and subscription/credit processing). For registered members, Supabase Auth processes email addresses, password credentials, and email-verification state. Stripe processes payment details; Clique receives purchase/session identifiers and entitlement/payment status needed to provide the service. App-store billing, advertising, analytics, or other processors should be added here only if enabled. Confirm the current provider list, data regions, subprocessors, and contractual roles before publication.

## Retention
Room data: intended to be cleaned up after about 24 hours; verify that cleanup is deployed. League data: retained through the league and the approved post-league retention period; this period still needs an owner decision and implementation. Closed reports: permanently deleted 7 days after moderator review, unless a documented legal hold applies; a daily Supabase Cron cleanup is defined in `supabase/moderation-and-privacy.sql` and must be confirmed running before publication. Pending reports remain until reviewed. Deletion requests: retain only until processing is complete, then remove or anonymize the request identity. Supabase Auth IDs and related records remain until a deletion request is completed; local app data remains until cleared by the user.

## Your rights
You can ask the controller to access, correct, or delete your personal data using **archangelproductions@gmail.com**. Settings lets you export or clear data saved on this device. Clearing local app data does not remove server records. Settings can submit a private account-deletion request and display a reference number; the request is manually processed, and the account is not deleted until processing is confirmed. Guest accounts have no email sign-in or recovery method, so keep the app data/session and the reference number when contacting support. Registered members can sign in with their verified email. Applicable rights and response procedures depend on the countries where Clique operates; have this notice reviewed for France before publication. A suitable postal contact address still needs to be established before public launch.

## Account controls and moderation
Players may use an anonymous guest account or create a free email account. Email verification and a password are required for league access; sign-in offers a remember-me choice and password-reset email. Users can locally block players, export local app data, or clear local app data. The app can submit private report and account-deletion requests after the SQL migration is deployed. Deletion is manually processed; it is not immediate or automatic. Do not claim reports are actively reviewed until named moderators are assigned and monitoring the queue.

## Children
The owner would like to support children from age **8**, but Clique does not currently have parental-consent or child-specific safety features. **The initial release is intended for ages 15 and older only.** A self-declared date-of-birth screen is used as a basic gate; the entered date is checked in the browser and not sent to Clique’s server or retained. An age-confirmation flag is stored with a member account; guest confirmation may be kept locally for offline play. This is not verified age assurance and can be bypassed. Do not allow under-15 access until French counsel reviews the service and a parental-consent process, reasonable verification, and child-appropriate protections are implemented. In France, consent-based processing by an online service offered directly to a child under 15 generally requires consent from both the child and a holder of parental responsibility. [CNIL information](https://www.cnil.fr/fr/le-cadre-national/la-loi-informatique-et-libertes?lang=fr).

## Changes
We will post updates here and change the draft date above. This file still contains owner-provided legal placeholders and must not be presented as a completed public policy until those facts and the live configuration are verified.
