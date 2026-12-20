# Current functional audit

| Area | Implemented behavior | Evidence / remaining check |
|---|---|---|
| Auth | Supabase email/password, refresh, Keychain, bearer ownership | Signup/onboarding and latest launch user-confirmed; live API exercised |
| Google / Apple | Browser Google and native Apple code | Provider setup/signing pending |
| Recovery | Six-digit email recovery code flow, readiness gate | SMTP/templates delivery pending |
| Onboarding resume | PDF/DOCX facts, empty profile merge, matching | HK: 1 education, 1 experience, 4 projects, 32 skills; arbitrary layout remains best effort |
| OCR | Vision recognition, clear error on failure | Actual CLI OCR unavailable; device check pending |
| Jobs | Live feed, scoring, preferences, likes/applied/dismissals, master-resume facts | Contract and live matching tests; Full Time filter corrected |
| Resume editor | Imported/legacy analysis, separate tailoring copy, atomic master selection | Swift/HTTP/Postgres checks; user review required |
| AI optimization | On-device model calls, review/Apply, stale/cancel/factual guards | Injected tests pass; actual generation error 1008 in CLI, device check pending |
| PDF/templates | Real facts, no invented empty-section data, actual export | Export smoke and three actual print-template fixture checks pass |
| Community/interviews | CRUD/actions, saved fields, attachments, server-backed questions | Existing contracts; newest screens still need interactive review |
| Notifications | Durable reads, real new-match opportunity feed/baseline/deduplication | Local/Postgres/live checks; APNs gated off pending setup |
| Account deletion | Durable intent, Auth delete, app-data cleanup/retry, stale-account guard | Local/Postgres fault tests and live disposable-account check |
| Deployment | Private PostgreSQL persistence, exact original bytes, Render Free | Live update 2f00e6d; initial migration/redeploy persistence verified |

Validation: 20 local backend tests passed; six isolated PostgreSQL tests passed; eight Swift smoke suites passed; native services/models/viewmodels typecheck. Latest full Xcode build and launch confirmed by the user. This is not an assertion of complete interactive, accessibility, visual or real provider/device acceptance testing. Decorative project GitHub labels are still presentation elements; the resume model does not provide a project repository URL editor.

The latest live acceptance result is recorded in Render-deployment.md. Setup and remaining device tests: Remaining-service-setup.md.


Certificate autofill update: local PDF/image extraction now fills supported title/issuer/issue-date/credential URL fields in the existing editor, with protected edits and explicit Save. Focused real text-PDF tests pass; actual Vision OCR and newest full Xcode build remain device/user acceptance checks. See Certificate-extraction.md.


Company identity update: original logos cover 420/422 registry companies; Silicon Labs (permission hold), Falcon (identity hold) and unknown names use a neutral building symbol. Generated monograms are removed. Card layout is preserved. Source audit and validation limits: see Company-badges.md.

Onboarding loading update: the approved merging-card screen gates the first dashboard on committed jobs, marks and recommendation scores. Progress reaches 100% only on current-account success; failures retry below 100%. Existing dashboard styling is unchanged. See Onboarding-loading.md for validation and device checks.

Match badge colors: 80–100% uses the existing green foreground/background; 60–79% uses yellow; below 60% uses red. The actual model was checked at 59, 60, 79, 80, 85, 86 and 100.

Standalone iPhone connection fix: explicitly embed ALINE_API_BASE_URL in Debug and Release Info.plists. Xcode-processed metadata and the actual APIClient verify hosted requests without scheme environment variables; explicit local development still works. See Connection-fix.md.

Returning sign-ins now reuse the approved preparation screen while the initial job feed is loading. This includes Google sign-in and restoration on fresh app launches; tab changes and ordinary foreground refreshes do not repeat the loader.

Job-feed consistency: completed catalogs persist in PostgreSQL across process restarts; partial initial company batches are no longer published. SQLite/PostgreSQL checks and live restoration of 1,103 job IDs passed. See Job-feed-consistency.md.

Resume AI audit: the user approved accurate error-message classification without layout changes. Temporary model readiness, request failures and unusable/rejected replies now have distinct messages; failed requests preserve the resume and retry remains explicit. Focused flow tests passed; real iPhone model execution remains a device check. See AI-resume-audit.md.
