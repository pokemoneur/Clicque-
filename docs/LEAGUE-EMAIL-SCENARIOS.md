# League email scenarios

Email is opt-in. The scheduled worker sends a separate subject and message for each scenario.

| Scenario | When |
|---|---|
| Round open | When the round changes to open |
| One hour left | One hour before the round deadline |
| Ten minutes left | Ten minutes before the round deadline |
| Rankings updated | When the round is scored and standings have been calculated |

Reminders are skipped if the player already voted, forfeited, disabled email, or the round has closed. Rankings still go to eligible participants who opted in. Existing in-game notifications remain unchanged. The scheduler's polling interval and mail delivery can introduce a delay.

Apply the existing league and email migrations first, then `league-email-scenarios.sql`. Deploy the updated `league-email` Edge Function. Verify the Gmail OAuth vault, worker secret and scheduler before enabling delivery. Test with an opted-in account and a staging league. This migration affects new round transitions; it does not backfill already-open rounds.
