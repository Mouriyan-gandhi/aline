# Remaining service setup and device checks

The code stage is prepared and the backend is deployed. The app design is preserved. Keep credentials in provider dashboards or the private local configuration, never chat or source control. Use free tiers; do not enable paid resources.

## Test the prepared app first

1. Open Aline-iOS-integrated/Aline.xcodeproj, choose Aline Cloud and your connected iPhone, then Command-R. The latest build/launch has been confirmed by the user.
2. With a test account, upload HK_AMAZ.pdf during onboarding. In the simulator, use the Files document picker; save the PDF into Simulator Files first, or use the existing private local file helper documented in Resume-upload-test.md. The phone can select the PDF from Files/iCloud Drive. Finish onboarding, inspect Profile facts, then Discover recommendations. Preferences and available jobs affect results; parsing does not guarantee a particular score/job.
3. For an existing account with an older upload, open its resume tile to trigger analysis, or reupload. Select the intended master resume. Existing profiles are not silently overwritten wholesale.
4. On an Apple Intelligence compatible iPhone with models downloaded, open a resume in the editor, select a bullet and use the existing AI action. Review the proposal, Apply, Save, then export PDF. For a job, use its resume-tailoring action; confirm a separate copy is created. Verify the saved text after reopening. Record any error wording without sending private resume text.
5. Try a scanned PDF separately to exercise Vision OCR. Text extraction and generated DOCX tests passed, but real OCR and real model generation could not be verified through this session's command-line services.
6. Check Full Time filtering, search/likes/applied, profile-built resume, actual exported PDF, community experience details and attachments, interview question save/upvote, notification read persistence and sign-out/sign-in. Delete only a disposable test account when checking account deletion.

## Google sign-in

1. In Google Cloud Console open Google Auth Platform. Create/select your team project; complete Branding and Audience. While in Testing, add the team's test Google accounts. Request only openid, email and profile scopes.
2. Under Clients create a **Web application** OAuth client: this app currently uses Supabase's system-browser OAuth flow. Add authorized redirect URI `https://zknhlogjjjeikeugsply.supabase.co/auth/v1/callback`.
3. In Supabase → Authentication → Sign In / Providers → Google, enable the provider and enter that client ID and client secret. Keep the secret in Supabase, not iOS.
4. In Authentication → URL Configuration → Redirect URLs add `alineapp-auth://auth-callback`. Preserve other required URLs. Save and test the existing Google button from a signed-out app.

Official guide: https://supabase.com/docs/guides/auth/social-sign-in/auth-google . Google client setup is needed even though email/password login already works.

## Native Sign in with Apple

1. Confirm that your team has actual Apple Developer Program enrollment in the Apple developer account membership page. The supplied Xcode screenshot showed Personal Team; registering a college email alone does not establish enrollment. Ask your institution whether it has an enrolled team and can invite you. No paid membership was purchased.
2. With that enrolled team, register/confirm the App ID matching `com.alineapp3.career` and enable Sign in with Apple. If your team cannot own this identifier, arrange the correct identifier/signing configuration before testing.
3. In Xcode target Aline → Signing & Capabilities choose the enrolled team and add Sign in with Apple. Let Xcode provision the entitlement.
4. In Supabase → Authentication → Sign In / Providers → Apple, enable Apple and add the app bundle ID to the allowed client IDs for native identity tokens. This prepared app uses native AuthenticationServices. Native-only integration does not require the web OAuth Services ID/client-secret rotation flow; configure those separately only if adding web Apple login.
5. Test on the signed device. Apple supplies the name on first authorization only; the code persists it when available.

Official guide: https://supabase.com/docs/guides/auth/social-sign-in/auth-apple . Provider and signing setup remain required; a successful fixture token test does not prove Apple login.

## Password recovery / email codes

1. Supabase → Authentication → Emails → Set up SMTP. Configure an SMTP provider/account you control within its free allowance. Verify its sender identity/domain as required by that provider. Enter its host, port, username/password and sender in the dashboard.
2. In Confirm signup and Reset password email templates use a code body containing `<p>Your Aline code is <strong>{{ .Token }}</strong></p>`. Save. In the Email provider settings set OTP length to six and verify expiry/rate limits.
3. Test an actual recovery email with a disposable account, code verification and new-password login. After delivery/templates are verified, set `ALINE_EMAIL_CODES_READY` to true in the app Debug/Release Info plists and rebuild.
4. Email confirmation is currently disabled for development, as requested. Re-enable it only after the signup-code flow is tested. Default Supabase SMTP is restricted and is not general team/public delivery.

Official guide: https://supabase.com/docs/guides/auth/auth-smtp . SMTP credentials are not the Supabase publishable key.

## Remote push

1. Use an enrolled Apple team. Add Push Notifications under Xcode target Signing & Capabilities and verify the generated aps-environment entitlement/profile. An APNs alert does not require adding unrelated background modes.
2. In Apple Developer → Certificates, Identifiers & Profiles → Keys create an APNs-enabled key. Keep the .p8 file private, and record its Key ID and Team ID. Do not add it to the app or Git repository.
3. In Render service Environment set `APNS_TEAM_ID`, `APNS_KEY_ID`, `APNS_PRIVATE_KEY` (PEM content), `APNS_TOPIC=com.alineapp3.career`, and `APNS_ENVIRONMENT=sandbox` for a development-signed app. Set `APNS_ENABLED=1` only after these are ready. For distribution use production environment and matching signing.
4. In app Debug/Release Info plists enable `ALINE_REMOTE_PUSH_ENABLED` for the configuration being tested, check its environment matches the backend, rebuild, and grant notification permission on device. Current flags are deliberately false, and Render APNS_ENABLED is 0.
5. With two disposable accounts, create a real community reply and check arrival/read state; verify opt-out and sign-out behavior. Server tests exercised mocked APNs requests only. Actual delivery is not yet verified.

The delivery/retry/feed tasks run inside the existing web process while it is awake. Render Free sleeps; this cannot provide guaranteed timely, always-on background alerts. No paid worker or keep-awake mechanism was created. See https://developer.apple.com/documentation/usernotifications/establishing-a-token-based-connection-to-apns and https://render.com/docs/free .
