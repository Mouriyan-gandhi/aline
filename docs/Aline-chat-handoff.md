# Aline — latest chat and development handoff

Updated 20 December 2026 for Harshit and Mouryan. This is a consolidated summary of the conversation, implementation and latest verification—not a verbatim chat export. It supersedes the earlier handoff's pending-feature and publication statements. Private credentials and personal document contents are excluded.

## Team requirements

- Preserve Aline's existing design, layout, navigation, components and copy unless the user explicitly approves a change. Functional integration was approved; the new loading screen was approved through three video concepts before implementation.
- Use free tiers only. No paid infrastructure was enabled.
- Ask before introducing further frontend changes outside the approved scope.
- A college Apple email does not by itself establish paid Apple Developer Program membership. The Xcode account shown in this chat was a Personal Team.

## Source and sharing status

The current prepared frontend and backend are together on this branch:

[Harshit-OO7/Aline-Backend — codex/supabase-render-20261219](https://github.com/Harshit-OO7/Aline-Backend/tree/codex/supabase-render-20261219)

- Frontend: `Aline-iOS/`
- Backend: `backend/`
- Backend tests: `tests/`
- Setup, feature and publication notes: `docs/`
- Latest deployed backend behavior commit: `0e7399e1999f09a4fa7bfabf70a7e301bdd6afdd`; later documentation commits retain that runtime.
- Returning-sign-in behavior commit: `2bf66521a4e540d2a1ee229567d27fb37110dca8`; the subsequent commit synchronized shared Xcode launcher metadata and audit documentation.
- The latest publication audit compared 1,180 tracked source, asset and test files. No runtime source changes were left unpublished. Personal iPhone signing settings remain local; the published test runner also supports the combined repository layout.

[PR #1](https://github.com/Mouriyan-gandhi/aline/pull/1) was merged before the latest loading-screen, match-color and standalone-connection updates. Mouryan's `main` still needs those later changes reviewed and merged. Its last checked revision was `599628bf46548c3d8f1e1efd23505c2f8c495edd`. The GitHub connector denied creation of a follow-up PR with HTTP 403; no follow-up PR or automatic merge is claimed.

[Compare the integration branch with Mouryan's main](https://github.com/Mouriyan-gandhi/aline/compare/main...Harshit-OO7:Aline-Backend:codex/supabase-render-20261219?expand=1).

Mouryan can get the complete updated source directly:

```sh
git clone --branch codex/supabase-render-20261219 https://github.com/Harshit-OO7/Aline-Backend.git
cd Aline-Backend
open Aline-iOS/Aline.xcodeproj
```

Private repositories require collaborator access. No new repository is required to use this checkout.

## Run the app

1. In the repository checkout, open `Aline-iOS/Aline.xcodeproj`. In the ZIP, open `Aline-iOS-integrated/Aline.xcodeproj` after extracting it.
2. Select **Aline Cloud**, select a simulator or connected iPhone, and press **Command-R**.
3. For a physical device, select your own team under the Aline target's **Signing & Capabilities** and enable automatic signing. If the bundle identifier is unavailable for your team, use a unique development identifier. Do not commit personal signing changes unintentionally.
4. The Apple Account used by Xcode may differ from the personal Apple Account on the iPhone.
5. Use your own disposable test account. For Google's current testing configuration, your Google account must be allowed as a test user.
6. After installing, stop the Xcode run and reopen Aline from the Home Screen to verify standalone operation too.

**Aline Local** points to the Mac's local development server for simulator work. An iPhone's `127.0.0.1` refers to the phone itself. Use **Aline Cloud** for the shared hosted backend.

GitHub pushes update source; they do not automatically update an installed iPhone app. Rebuild/install the latest source through Xcode. No App Store or TestFlight distribution was performed.

## Hosted services

- [Live backend](https://aline-backend-s4n8.onrender.com)
- [Backend health](https://aline-backend-s4n8.onrender.com/health)
- [Render dashboard](https://dashboard.render.com/web/srv-dcj35urtqb8s73b5961g), requiring appropriate account access.
- Supabase project: `https://zknhlogjjjeikeugsply.supabase.co`.
- Render workspace: the user-confirmed **My Workspace**; Free compute, Singapore region.
- Live backend revision: `0e7399e1999f09a4fa7bfabf70a7e301bdd6afdd`.
- Live deployment: `dep-dcjqr2rncjis73astqsg`; automatic deployment is off.

At the latest check, Render was not suspended and health returned HTTP 200 with `status: ok`, `auth_mode: supabase` and `data_store: postgresql`. The later job-feed consistency update and additive private snapshot table are deployed; the new process restored the completed 1,103-job feed immediately before refreshing.

Supabase Auth settings returned HTTP 200 with Google enabled. The user confirmed Google sign-in on a real iPhone, including opening Aline from its Home Screen.

Persistence uses a backend-only private PostgreSQL schema. Uploaded original files are stored as BYTEA with account records; no separate object-storage bucket is claimed. Private database/admin credentials stay outside Git and the shared ZIP. Render Free can sleep; its web process cannot guarantee continuously running background work or timely push delivery.

## Implemented integration and fixes

### Authentication and standalone iPhone connection

Email/password authentication, Google browser-based authentication, Keychain session storage, refresh guards and server-derived account ownership are connected. Email confirmation was disabled for development; the user confirmed signup opens onboarding.

Google uses Supabase's browser flow with a Google **Web application** OAuth client. Google's redirect is the Supabase HTTPS callback; Supabase allows `alineapp-auth://auth-callback` to return to Aline. The client secret belongs in Supabase, not the app or Git.

A recurring Home Screen sign-in failure was traced to missing `ALINE_API_BASE_URL` in the installed app's processed Info.plist. Xcode supplied the address during Command-R, but a standalone Debug launch fell back to phone localhost. Debug and Release source plists now explicitly embed `$(ALINE_API_BASE_URL)`. Xcode-processed metadata and actual APIClient bundle fixtures verified the fix and preserved explicit local-development overrides. The user subsequently confirmed Home Screen Google sign-in works.

### Loading before the first dashboard

The approved loading screen shows job cards merging into one final **Your opportunities** card, using Aline's existing pastel gradient and typography. It now covers:

- Finishing onboarding through **Explore Opportunities**.
- Signing back into an existing account, including Google sign-in.
- Restoring an authenticated account on a fresh app launch.

Progress follows completed request milestones: preparation, saved profile, listings, saved/applied marks and recommendations. It reaches **100% only after the current account's mapped opportunity array commits**, then shows the final card briefly and fades into Discover. The concept video's fixed duration is not imposed on real requests.

Animated company names and job titles come from the actual feed. Failure stays below 100% and offers retry. A valid empty response can complete into the existing empty state rather than hanging or inventing jobs. Stale-account results cannot release another account's gate. Reduce Motion uses static artwork. Ordinary tab changes and refreshes of an already open dashboard do not replay the screen.

The existing account can test this normally by signing out and signing in again; no onboarding reset or debugger command is now needed. The latest returning-sign-in screen still needs a normal physical-device acceptance run.

### Match badge colors

The shared badge foreground and background now use:

- **80–100%:** green, including exactly 80%.
- **60–79%:** yellow.
- **Below 60%:** red.

This request changed badge colors. The separate Recommended grouping still uses its existing greater-than-85% rule.

### Original company logos

Original bundled artwork covers **420 of 422 registry companies**, plus TCS and Infosys: 422 new unique assets. Generated monograms were removed. Unknown names use a neutral building symbol.

Silicon Labs remains neutral because its guidelines require written permission and the user confirmed none is available. Falcon remains neutral because the inactive board does not establish which company it represents. Public source URLs, image hashes, collection licenses and brand-ownership notes are included. Public availability does not provide blanket trademark authorization.

The audit also found the backend's Astera Labs entry points to an Astera Institute board. The displayed Astera Labs logo was corrected, but the underlying job-source identity still needs a separate audit.

### Resumes, matching and export

Real PDF/DOCX upload, original-byte storage/download, structured resume analysis, onboarding profile merging and selected-master job matching are connected. Scans have a Vision OCR path. Explicit user preferences remain authoritative and extraction is best effort.

Build Resume from Profile uses real profile facts. Imported documents are protected from later profile refreshes. Job tailoring makes a separate copy. Invented template contact/education/achievement fallbacks were removed. PDF export creates an actual file. Full-time filtering and saved community experience details were corrected.

Foundation Models resume optimization is implemented with availability checks, review/Apply, cancellation and stale-result protection. Injected-generator tests passed; actual compatible-iPhone generation still needs acceptance testing. No paid external AI API was added, and generated edits still require review.

### Certificate extraction

Certificate autofill is implemented in the Achievement editor using local PDFKit/Vision extraction for title, issuer, issue date and credential URL. It protects typed values, handles ambiguous dates conservatively and lets the user review before Save. A resume listing several credentials is not treated as one certificate.

At the user's request, pre-upload and unreadable-document popups were removed; uncertain fields remain available for manual entry. Fictional text/scan/no-date certificate samples are supplied in repository `Tests/Fixtures` and ZIP `sample-certificates`. Text-PDF extraction passed; real scan OCR needs device acceptance.

### Community, notifications and deletion

Community/interview APIs, persistent notification read state and real opportunity events are connected. Opportunity notifications use baseline suppression, deduplication and preferences.

Coordinated account deletion covers Supabase Auth and application data, with durable retry intent and safeguards against stale requests recreating deleted accounts. Temporary live-account isolation/deletion checks passed. This is not a claim that all infrastructure/provider logs are erased.

Apple sign-in and APNs integration code exist, but the external setup and real delivery tests remain pending. APNs is gated off.

## Verification and limits

- Earlier integration checks: 20 local backend tests and six isolated PostgreSQL checks passed.
- Hosted disposable-account checks covered authentication, original uploaded bytes, account isolation, matching, notifications and coordinated deletion. Test accounts/documents were removed afterward.
- All 11 Swift fixture suites passed for the onboarding implementation, including slow recommendations, failure/retry, stale-session suppression and valid empty feeds.
- After extending the gate to returning accounts, the focused authentication and preparation suites passed again: returning login, fresh-session restoration and no replay on an already active session.
- Match colors were checked at 59, 60, 79, 80, 85, 86 and 100.
- Original-logo mappings, asset hashes/references and focused native typechecks passed.
- The standalone backend fix was checked using Xcode-processed metadata and the actual APIClient in bundle fixtures; the user confirmed the resulting iPhone sign-in works.

Full command-line builds remain limited by Simulator/Swift macro service access in this session. Focused typechecks and fixture tests do not establish that every screen was exercised. Latest complete-device visual/accessibility testing, real AI generation and scan OCR remain acceptance steps. Using Apple frameworks does not guarantee App Review approval.

## Next steps for Mouryan

1. Check out the integration branch or extract the latest ZIP and build **Aline Cloud**.
2. Review and merge the frontend changes made after PR #1 into the intended shared main branch.
3. Test existing-account Google sign-in from both Xcode and the Home Screen. Confirm the loading screen remains until jobs are ready and opens the dashboard smoothly.
4. Test onboarding resume upload, matching, certificate autofill/manual fallback, PDF export and the usual profile/community flows.
5. Test compatible-device AI and real scanned-document OCR.
6. Complete Apple provider setup, recovery-email delivery and APNs configuration only when ready; keep the free-tier constraint. Review the actual privacy-policy link, privacy disclosures and brand-use permissions before distribution.
7. Audit the Astera Labs/Astera Institute feed mismatch and obtain a verified Falcon identity; keep Silicon Labs neutral until permission is obtained.

Supporting files include `Publication-status.md`, `Connection-fix.md`, `Onboarding-loading.md`, `Company-badges.md`, `Company-logo-sources.json`, `Certificate-extraction.md`, `feature-audit.md` and `Remaining-service-setup.md`. Private service credentials, personal resumes and signing keys should not be shared alongside this handoff.

## Subsequent job-count consistency fix

A report of 1,000+ opportunities falling to 102 exposed a backend bug: process-only cache plus early per-company publication on cold start. The backend now durably stores completed company-grouped catalogs in the private PostgreSQL schema, restores them before refresh, and waits for a complete first scrape when no snapshot exists. Existing source-failure retention persists between restarts. 23 SQLite HTTP checks and five isolated PostgreSQL checks passed. The initial snapshot was seeded from a verified completed live 1,103-job public catalog; user records were not accessed. Backend implementation commit: 0e7399e. Deployment verification is recorded in Job-feed-consistency.md; earlier statements that no backend redeploy was needed refer to the preceding frontend-only changes.

Live outcome: backend 0e7399e is deployed as dep-dcjqr2rncjis73astqsg. The new process restored exactly the previous completed 1,103-job catalog; health returned 200 and the feed stayed complete while refreshing. Existing iPhone builds receive the backend fix after fetching again, without reinstalling. Counts still legitimately vary with sources, job closures and user matching/filter settings.

## Subsequent resume AI audit

The user reported AI unavailable once and successful output later. Availability is checked afresh per request; Apple documents temporary model preparation states. The exact iPhone failure was not captured. The audit confirmed that every resume AI error was misleadingly prefixed AI unavailable. The user approved accurate messages with the design unchanged. Readiness errors, context/rate/timeout/language/refusal/session errors, invalid replies and rejected facts are now distinguished; no automatic retry or auto-apply was added. Focused injected-generator tests passed, including failure followed by recovery. Native iOS service/model/viewmodel typechecking passed. The real Mac model probe failed despite reporting available, so actual iPhone model generation still requires acceptance testing. Install this frontend update through Xcode; no Render redeploy is needed. See AI-resume-audit.md.


## Licensed interview catalogue (2026-12-21)

User approved connecting a licensed alternative while preserving the original company selector and topic grid. Added 124 unique coding exercises with Java reference solutions, 236 company associations across 15 companies from MIT-licensed kdn251/interviews, pinned revision 03fdcb2703ce72dc0606748733d0c13f09d41d21. New Aline-authored prompts omit upstream problem statement comments; each answer retains copyright/license and source URL. Thirteen malformed or known-broken source files were excluded. No app View or Theme files changed. Original company order is retained with extra catalogue companies appended. Imported rows are not flagged as user-reported or AI-generated.

Import is transactional and hash-idempotent; normalized associations support company filters without duplicating general practice. User contributions, saved IDs, votes and private notes survive updates. RLS applies to the three new private metadata tables. Five SQLite and five isolated PostgreSQL catalogue contracts passed, plus 23 existing HTTP contracts, real Swift viewmodel/HTTP checks, and iOS services/models/viewmodels typecheck. This is a coding catalogue, not populated behavioral interviews or verified current company questions; no synthetic interview experiences were created. Normal Xcode/device visual acceptance remains with the user. See Interview-catalog.md for source, limitations, rebuild and test steps.

Deployment completed: source e87bb73264bd6516c30be3b3b06a18e9489983ff, Render deploy dep-dckbs5dbedkc73a6iaag live. Live database has the exact 124 bundled exercises and 236 company associations; API health 200 and provenance schema verified. Example counts: Amazon 24, Google 57, Meta 62, Microsoft 9. Run Aline Cloud with Cmd-R, then Community → Interview Questions → company → Software Engineer → Array & DSA. Existing Skip controls provide general practice.


## Interview results overflow correction (2026-12-21)

User reported results extending sideways and navigation inaccessible. Reproduced actual card width 424 for a 342-point proposal. Removed fixed horizontal sizing from metadata pills and bounded InterviewWizardFlowView to GeometryReader safe-area size; role/topic labels have layout priority. Existing font/color/padding/grid and navigation button actions are unchanged. Native regression suite tests all 124 catalogue cards plus two stress cases across four phone widths and two text sizes; 3,024 measurements passed. Full edited view passes Swift syntax parse. This is an iOS-only fix requiring Aline Cloud Cmd-R, with real iPhone navigation acceptance still pending. See Interview-layout-fix.md.


## Interview Save/Upvote immediate feedback (2026-12-21)

Live logs showed successful toggle POSTs followed by full-bank GETs, with approximately 4–5 seconds between acknowledgement and the refresh. Client now updates saved/upvoted state immediately, suppresses duplicate in-flight toggles per question/action, reconciles the server boolean on success without a bank reload, and rolls back plus safely reads after failure/lost response. No automatic toggle replay. Account-generation/token guards isolate late responses. No app view/style/copy/navigation or production backend changes. Focused delayed/failure Swift HTTP tests passed along with existing viewmodel/request-state suites and iOS services/models/viewmodels typecheck. Rebuild Aline Cloud with Cmd-R. Details: Interview-actions-fix.md.


## Community/Interview responsive and reversible actions (2026-12-21)

The user reported that the prior pending-request guard prevented a second tap from reversing Interview Save/Upvote. A shared ToggleIntentCoordinator now preserves every tap’s latest desired state, updates immediately, coalesces opposing intents where possible and serializes confirmed toggles until the latest state is reached. Ambiguous/failed POSTs are safely read back, never replayed automatically. Applied to Interview Save/Upvote, Community post Save/Like, comment/reply Like and Follow.

Comments/replies and deletion are optimistic, with confirmed-ID aliasing, failure recovery and no success-path detail GET. Shares update immediately, preserve pending counts and are wired at both discussion header/footer. Initial discussion details load at most four concurrently in original feed order; comments match the existing newest-first label. Publish/Submit/Send show progress inside unchanged button bounds. Duplicate-question “Upvote Existing” ensures a vote instead of toggling it off.

User explicitly approved report wiring and accurate confirmation. Report Comment/Reply now persist private feedback (category Community report) and show confirmed success/failure; no moderator/review-time promise remains. Manual team triage is required; no email/Slack automation.

Focused Interview and Community HTTP suites, existing viewmodel/request-state/AI checks and iOS models/services/viewmodels callback typecheck passed; edited UI parses. Original company/topic grid source unchanged, prior layout constraints retained. Physical iPhone taps/share-sheet/keyboard/navigation acceptance remains with the user. Rebuild Aline Cloud with Cmd-R. Runtime backend/API/schema unchanged, so no Render redeploy needed. Full details: Community-interview-button-audit.md.
