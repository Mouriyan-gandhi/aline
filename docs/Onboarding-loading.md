# Sign-in and onboarding opportunity preparation

After Explore Opportunities, or after signing back into an account that has completed onboarding, Aline displays the approved themed loading screen: company job cards converge into one central card, a progress bar increases, and a final Your opportunities card appears before a smooth dashboard fade. Existing dashboard layout, cards, navigation and the launch splash are preserved.

The screen first covers the existing onboarding save. After that succeeds, the main view keeps the dashboard unmounted while it loads the saved profile, job feed, saved/applied marks, and recommendation scores. The animated cards use real job titles and company names from that feed and the shared local logo component. Before listings arrive, it shows a generic preparation illustration, not invented employers or roles.

Progress represents completed work stages, not elapsed seconds or byte counts: preparing 4%, saved profile 18%, listings 48%, marks 64%, recommendations 90%. It reaches 100% only after the current account's mapped/sorted opportunity array has committed. It then gives the bar/final card 1.1 seconds to finish animating and fades to the dashboard over 0.5 seconds. An animation timer never opens the dashboard. Fast responses do not incur the 8-second delay shown in the concept video.

Failed profile/job requests stay below 100% and offer Try Again. Successful empty results can finish and show the app's existing genuine empty state; the app does not invent jobs or wait forever for a nonempty result. Existing finite request timeouts apply. Other tabs and notifications load after the onboarding job gate, so they do not delay the first populated dashboard.

Preparation runs after completed onboarding, every successful returning sign-in (including Google), and restoration of an authenticated account on a fresh launch. It does not replay on tab changes or ordinary foreground refreshes of an already open dashboard. A session reset removes animation data, and stale request callbacks cannot release another account's gate. The pending marker is cleared on successful preparation or sign-out/cache clearing.

The view supports Reduce Motion with static artwork, scrollable content for smaller screens/larger text, and a labelled VoiceOver progress value. Decorative company-card artwork is hidden from accessibility because the actual dashboard provides the real interactive job cards.

## Verification

All 11 Swift fixture suites passed. The isolated HTTP fixture covers delayed recommendations, success after data commit, recommendation failure/retry, account reset during requests, and a successful empty feed. The fixture code is test-only; no production backend code or Render deployment is needed. Identity/asset tests are retained.

The new view typechecks for the iOS Simulator target and the exact refresh function bodies typecheck with check-only state/push scaffolding. The visual check renders the view content with a check-only property wrapper and a fixed layout in place of the platform scroll container. These do not replace a full app run: this session cannot access Simulator runtime services, so the newest complete app must still be built/run through normal Xcode.

To verify on device: choose Aline Cloud, press Command-R, and use a disposable new account to complete onboarding. Confirm the loader appears on Explore Opportunities, stays below 100% until the real job cards are ready, then fades into Discover. On a failed connection, confirm Try Again appears without opening an unfinished dashboard. For an existing account, sign out and use Continue with Google again: the same loader should now appear until the initial jobs commit. A fresh Home Screen launch that restores the account is covered too. Returning to an already open dashboard or changing tabs should not replay it.

Publication: source is pushed to Harshit-OO7/Aline-Backend, branch codex/supabase-render-20261219. Previous PR #1 was already merged before this update. The GitHub connector returned 403 Resource not accessible by integration when creating a follow-up draft PR; no new PR was created. The source branch is available for review and testing.

Returning-account regression: authentication fixtures assert that both explicit returning login and stored-session restoration open the job gate even with no pending onboarding marker; a restore call on an already authenticated dashboard leaves the gate closed. The existing slow-request/failure/retry/stale-session loading tests are reused.
