# Clique developer dashboard

The developer dashboard is available from **Settings → Developer access**. It is an owner operations area, not a public profile page. The app can show the entry point to everyone, but the Edge Function permits data access and changes only when both checks pass:

- The active Supabase session belongs to `charlesniagnebiz@gmail.com`.
- The entered passcode matches the server secret `DEV_PASSCODE`.

The passcode and AI provider key stay on the server. Never put either value in `www/` files or commit them to Git.

## Dashboard sections

- **Overview:** registered, verified and guest accounts; sign-ins in 24-hour, 7-day and 30-day windows; new accounts; league counts; pending reports and deletion requests. Sign-in activity is not a game-session count.
- **Accounts:** searchable account list, ID, email-verification state, creation and last sign-in, guest state, and suspend/restore controls.
- **Leagues:** status, mode, visibility, round, host, recruitment deadline, participant counts and forfeits.
- **League access:** the existing approved tester control for granting or removing free league testing access. Payments stay locked.
- **Reports:** private report content, status, reviewer notes and review history. Urgent reports target review within 24 hours; all reports within 48 hours.
- **Deletion requests:** queue and status tracking. Marking a request complete does not delete the Auth user; finish that action in Supabase Auth and then record it.
- **Payments:** states that league checkout and credit purchases are paused; it does not invent revenue figures.
- **AI settings:** configure and test the server-side AI provider without revealing the stored API key.

## Deployment requirements

1. Deploy the updated `admin-config` Edge Function to the Clique Supabase project.
2. Confirm `DEV_PASSCODE` exists as a Supabase Edge Function secret. Keep the existing private value if unchanged; do not add it to GitHub.
3. Confirm `supabase/moderation-and-privacy.sql` is applied before using reports and deletion requests.
4. Confirm the league schema migrations are applied before using league monitoring.
5. Publish the updated `www/index.html`, `www/admin-dashboard.js`, and service worker so the browser loads the dashboard and refreshes its cached app shell.
6. Sign in with the owner email, open **Settings → Developer access**, enter the passcode, and verify each dashboard section.

The account and moderation screens rely on Supabase service-role access inside the Edge Function. Do not move those queries into browser code or give ordinary users direct table access.

