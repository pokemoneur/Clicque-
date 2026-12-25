# Native league push notifications

The four scenarios share the round schedule in league-email-scenarios.sql. Push and email consent are independent. Users opt in from native Settings. A reminder is skipped after voting or forfeiting. Tapping an alert opens the league if the signed-in user still has access.

## Setup before enabling

1. Apply the league migrations, league-email.sql and league-email-scenarios.sql, then league-push.sql in staging. The scenario queue is used even if email delivery is disabled.
2. Run npm install and npx cap sync. Create the native projects with npx cap add android and npx cap add ios if absent. Install the Capacitor 7 push plugin from package.json. Add the Firebase Android app for the permanent application ID and its google-services.json. Follow Capacitor's Android setup.
3. For iOS, enroll in the Apple Developer Program, enable Push Notifications for the bundle ID and Xcode target, configure signing and create an APNs token signing key. Test on a physical iPhone.
4. Configure Edge Function secrets FCM_PROJECT_ID, FCM_CLIENT_EMAIL, FCM_PRIVATE_KEY for Android and APNS_KEY_ID, APNS_TEAM_ID, APNS_PRIVATE_KEY, APNS_BUNDLE_ID for iOS. Use PKCS#8 keys. APNS_SANDBOX=true is for development tokens only. Separate sandbox and production workers/queues or use production builds for testing.
5. Deploy league-push with JWT verification disabled and a strong LEAGUE_PUSH_WORKER_SECRET. Store the worker secret in Vault for a protected scheduled POST with X-Worker-Secret. Enable LEAGUE_PUSH_ENABLED=true only after a controlled test.
6. Test opt-in, denial, sign-out, token rotation, each scenario, foreground/background delivery and notification taps on both platforms. Check failed deliveries and monitor provider quotas.

No live push is enabled by these files. Apple and Google credentials must stay in server secrets. Browser/PWA push is outside this native integration.
