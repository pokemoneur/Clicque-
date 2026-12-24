# Clique launch checklist — Google Play and Apple App Store

Status reviewed 9 November 2026. A checked item means the repository contains the indicated draft or configuration. Physical-device testing, store approval and production settings require separate verification.

## Release identity and scope
- [x] Working public name CLIQUE and supplied Q icon in the PWA icon set.
- [x] Capacitor configuration uses `com.clicque.game` and `www/`.
- [ ] Owner: confirm the permanent app ID before creating native projects. Confirm rights to the name and all artwork, characters, music and other assets intended for distribution.
- [ ] Owner: confirm a public support email, support URL and privacy policy URL on a domain you control. Do not publish a private home address without reviewing legal disclosure requirements.
- [ ] Owner: choose initial countries, age audience and whether leagues, voice and purchases are included in version 1. Review the existing 15+ gate and applicable child privacy requirements before allowing younger users.

## Backend and safety — before public release
- [ ] Verify production Supabase migrations and restrictive row-level policies against a staging copy. Test that users cannot read private rooms, other accounts, admin data or private league state without authorization.
- [ ] Test signup, email verification, password recovery, persistent login, guest access, sign-out and expired sessions.
- [ ] Test public/private room creation, correct and incorrect codes, invitations, reconnect, host disconnect, complete rounds and voting with two real accounts.
- [ ] Test league enrollment, access restrictions, voting once, deadlines, automatic results, standings and forfeits. Keep paid leagues disabled until billing and access are verified.
- [ ] Verify reporting, blocking, moderation response, contact channel and urgent escalation. Provide a way to filter objectionable user content and prevent abusive users from contacting others.
- [ ] Verify in-app account deletion and the Google Play web deletion request link. Delete associated data as required, document necessary retention and process requests to completion.
- [ ] Review privacy policy and data inventory for email, age, aliases, avatars/photos, chat, voice, AI processing, payments and analytics. Disclose third-party processing and retention accurately.
- [ ] Keep secrets server-side, test admin denial for ordinary accounts, review logs and set cost alerts. Verify backup and recovery.
- [ ] Keep microphone and camera optional. Verify permission prompts, refusal, mute/leave and reporting. Disable public voice until moderation and network relay needs are resolved.
- [ ] Review intellectual property rights and obtain permission for third-party characters or replace unlicensed assets before distribution.

## Build and test — project work
- [x] Web manifest, service worker, responsive web app and Capacitor dependencies are present.
- [ ] Run `npm ci`, `npm test`, and `npm run sync` in the project root. Resolve failures.
- [ ] Create or verify native Android and iOS projects using Capacitor. Commit appropriate project files and exclude signing secrets.
- [ ] Configure native icons, launch screens, microphone/camera usage descriptions and deep links. Test OAuth callbacks in the native wrapper.
- [ ] Check offline startup, updates, touch targets, accessibility, translations, low bandwidth, background/resume and screen sizes.
- [ ] Run full games on physical Android and iPhone devices, including two-account multiplayer, account deletion and permissions. Record device and build results.
- [ ] Ensure the native app offers a reliable, complete game experience and meets store quality requirements.

## Google Play
- [ ] Owner: create and verify a Play Console developer account. Full distribution normally has a US$25 one-time registration fee; local requirements may vary.
- [ ] Build a signed Android App Bundle (AAB), set version name/code and protect the signing key. Configure Play App Signing.
- [ ] Check current target API requirements immediately before upload. Google's published schedule specifies Android 16 / API 36 for new phone apps from 31 August 2026.
- [ ] Prepare store title, short/full description, icon, feature graphic, phone screenshots, support contact and privacy URL.
- [ ] Complete Data safety, content rating, target audience, ads declaration, app access instructions and account deletion URL.
- [ ] For qualifying new personal accounts, run a closed test with at least 12 testers opted in continuously for 14 days, then apply for production access.
- [ ] Upload to internal/closed testing, review pre-launch reports and resolve issues. Configure Play Billing for digital purchases where required.
- [ ] Owner: review declarations, submit production release and respond to Google review.

## Apple App Store
- [ ] Owner: enroll in Apple Developer Program. Standard membership is US$99/year or local equivalent. Individual enrollment displays the legal seller name.
- [ ] Use a Mac with current Xcode and the SDK required by Apple at submission time. Configure signing, bundle ID, capabilities and version/build numbers.
- [ ] Archive and upload through Xcode to App Store Connect. Test using TestFlight and resolve crashes and permission issues.
- [ ] Prepare screenshots for required device sizes, description, keywords, support URL, privacy URL, age rating and App Privacy answers.
- [ ] Supply reviewer access or a working demo account, explain multiplayer and provide review instructions.
- [ ] Verify in-app account deletion and user-generated content safeguards. Configure StoreKit purchases where required.
- [ ] Owner: complete agreements, tax and banking forms if selling, submit for review and address feedback.

## Payments and notifications
- [ ] Keep league payments locked until entitlements, refunds, restore purchases and server-side verification work.
- [ ] Review each store's current digital-goods billing rules and regional exceptions before using Stripe in a native app.
- [ ] Test notification consent, unsubscribe/preferences, delivery and bounce handling. Verify the configured sender and scheduled worker before enabling reminders.

## Low-cost launch path
- [ ] Pilot the free installable PWA from the existing public site with invited players. Test installation on Android Chrome and iPhone Safari.
- [ ] Track completed games, return play, room errors, reports and service costs with privacy-conscious metrics.
- [ ] Use feedback to decide whether to pay for store enrollment. Native store publishing generally requires the fees above and access to build/test equipment.

## Official references
- [Google Play testing](https://support.google.com/googleplay/android-developer/answer/14151465)
- [Google Play target API](https://support.google.com/googleplay/android-developer/answer/11926878)
- [Google Play user data](https://support.google.com/googleplay/android-developer/answer/10144311)
- [Apple enrollment](https://developer.apple.com/help/account/membership/program-enrollment)
- [Apple review guidelines](https://developer.apple.com/app-store/review/guidelines/)
- [Apple account deletion](https://developer.apple.com/go/?id=ar-ad-support)
