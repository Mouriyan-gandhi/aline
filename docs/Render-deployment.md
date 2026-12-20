# Aline Supabase migration and Render Free deployment

## Deployed service

- API: https://aline-backend-s4n8.onrender.com
- Health: https://aline-backend-s4n8.onrender.com/health
- Dashboard: https://dashboard.render.com/web/srv-dcj35urtqb8s73b5961g
- Workspace: My Workspace, confirmed by the user.
- Compute: free; region: Singapore; one Docker web service, rootDir backend.
- Source: https://github.com/Harshit-OO7/Aline-Backend/tree/codex/supabase-render-20261219
- Current live backend commit: 0e7399e1999f09a4fa7bfabf70a7e301bdd6afdd
- Current live deployment: dep-dcjqr2rncjis73astqsg
- Earlier free-compute fix: dep-dcj3ahmq1p3s73f4umfg, replaced by the current deployment.
- Initial deployment: dep-dcj35vbtqb8s73b596tg, historical.
- Persistence redeployment: dep-dcj37meq1p3s73f4mtvg, historical.
- Auto-deploy is off; future branch pushes require an explicit deploy.
- Existing opensync-api was left untouched. Main branch was not changed.

Render Dashboard/MCP settings are the deployed configuration, not a managed Blueprint.
DATABASE_URL is supplied privately through Render environment configuration. No private
values are committed or embedded in iOS. No paid disk, database, compute or worker was created.

## Migration

A consistent private SQLite snapshot was created after stopping the old API. Only the
snapshot received additive schema upgrades; the original development database remains.
The importer created the private aline PostgreSQL schema and copied all 17 feature tables
in one data transaction. It compared every value, including original uploaded file bytes,
before committing. Imported records: two users, two resumes, two source files, one job mark;
other feature tables were empty. Legacy device ownership was retained without reassignment.

Original files are in PostgreSQL BYTEA columns, alongside their metadata. This consumes the
Supabase database allowance. No separate object-storage bucket is claimed or required for
this deployment. Data does not depend on Render's ephemeral filesystem.

Schema/table access is revoked from PUBLIC, anon and authenticated database roles. RLS is
enabled without public policies. The trusted backend validates each private request through
Supabase Auth and derives ownership from the verified subject. Pool connections use TLS,
bound parameters, transaction-local schema settings, bounded pool size and no prepared
statements, compatible with the transaction pooler. Render startup rejects missing database
configuration instead of silently creating a temporary SQLite database.

## Evidence

- Fifteen local SQLite HTTP contract tests pass; cloud-only cases are skipped unless a
  PostgreSQL contract URL is explicitly provided.
- Fourteen PostgreSQL HTTP cases were exercised in disposable schemas. The first pass found
  two incompatibilities: integer-backed onboarding flags receiving booleans and SQLite-style
  named notification parameters. Both were corrected and their complete cases rerun passed.
- The separate migration check passed: exact original bytes, repeat startup/reads, duplicate
  import protection, refusal to merge into populated tables, topic filtering, schema grants
  and RLS. The private importer retains an import fingerprint for idempotence.
- Seven Swift smoke suites passed against a disposable backend, including real DTO/view-model
  contracts, request state, uploads, PDF export, Auth races and injected on-device AI flows.
- iOS services/models/view models typecheck; all Swift files parse; scheme XML and project
  plist syntax validate. A normal Xcode rebuild of the newest app remains the user's step.
- Live hosted checks used two temporary Supabase Auth accounts, obtained real password
  sessions and verified missing/invalid bearer rejection, profile isolation even with spoofed
  device IDs, source PDF upload/download, cross-account file denial and community notifications.
- Saved profile and exact PDF bytes survived a second Render deployment of the same commit.
  The temporary feature records and Auth users were then removed successfully.
- Live employer jobs loaded; the initial acceptance snapshot contained 1,017 postings. This
  proves the endpoint is serving real sources, not completeness for every employer or proof
  of application submission to employer sites.
- Local API /health also reports postgresql: Start Backend.command loads this Mac's private
  configuration and uses the same durable records.

## Free-compute follow-up

A final GET /jobs check initially received a 502. Render's event history reported a
five-second HTTP health-check timeout; measured memory remained below the Free limit.
The feed previously encoded/compressed its large response on the serving event loop.
It now incrementally serializes and compresses off that loop, caches compressed versions,
streams JSON for clients without gzip, and preserves ETag/304 behavior. Company scraping
has a global concurrency bound of four on Render. A regression holds compression blocked
while verifying that health requests complete, and covers gzip/plain/unchanged responses.
The fix remains on the Free plan and does not change the app design. After rollout,
both compressed and uncompressed live feeds returned HTTP 200. Two simultaneous gzip
feed requests returned 915 and 928 live postings as additional employer batches arrived;
all eight concurrent PostgreSQL health probes passed, with the slowest taking 2.837 seconds.
Render's event history showed no server failures after the corrected deployment became live.
Original database counts remained two users, two resumes/files and one job mark after test
cleanup; zero disposable test schemas remained.

## Test the app

Open Aline-iOS-integrated/Aline.xcodeproj, select **Aline Cloud**, choose your simulator or
USB-connected iPhone, and press Command-R. Sign in with the existing Supabase account.
The HTTPS backend URL is also in Debug and Release bundle settings so installed apps can
launch without Xcode's environment variables. Aline Local retains its localhost override.
No app layout, styling or navigation changed in this deployment stage.

Render Free can sleep after 15 idle minutes and take roughly a minute to wake. Free usage
is shared with the workspace's other services; no always-on guarantee is made.
Reference: https://render.com/docs/free

This finishes the requested migration/hosting stage, not every outstanding feature. Google/
Apple provider setup, recovery delivery, full account deletion, parsing/OCR, remaining sample
resume facts and APNs are still listed in Completion-access.md. Real Foundation Models and
interactive UI behavior need a compatible device/Xcode run. No full GUI test is claimed.


## Completion deployment: 2f00e6d

Earlier backend commit `2f00e6dbb0f46f9e0b85daf5496b77f826d51c48` was deployed as `dep-dcjc12jtqb8s73c03b60`, before the completed-feed update below. The backend admin secret is now configured privately for coordinated account deletion. APNS_ENABLED remains 0; no APNs key was supplied and no paid worker was created.

Live acceptance passed with two disposable Supabase accounts: original HK_AMAZ PDF bytes uploaded/downloaded unchanged, private file isolation, selected-master source-backed Python skills and live recommendations, community replies, persistent notification read state, opportunity endpoint, gated push configuration, and coordinated Auth/data deletion. A spoofed device ID could not redirect deletion to the other account. Deleted account password login failed and the other account remained accessible. Both temporary accounts and their uploaded data were removed.

A concurrent job-feed request and eight health checks passed; slowest health response was 1.93 seconds. Local validation: 20 backend tests and six isolated PostgreSQL checks passed. Eight Swift smoke suites, native service/model/viewmodel typechecking and three actual print-template fixture checks passed. The user confirmed the newest full Xcode build succeeds and launches.

Actual on-device AI generation and Vision OCR remain device acceptance checks; command-line service execution failed here. Google sign-in is now configured and user-confirmed on the iPhone, including Home Screen launches. Apple provider setup, recovery email delivery and real APNs delivery still need their separate setup. Follow Remaining-service-setup.md.

## Prior frontend-only publication check (superseded by the feed deployment below)

The current integration branch includes original company logos, certificate extraction, onboarding/returning-login preparation, the >=80% green match badge, and the bundled backend-address fix. All non-documentation backend files match the live 2f00e6d deployment, so these frontend updates require no Render redeployment or database migration. The live service remains Free and health returned HTTP 200 with PostgreSQL storage. Auto-deploy remains off. GitHub publication does not install a new iPhone binary; use Command-R in Xcode. Mouryan's main still needs a follow-up merge of the frontend commits made after PR #1.

## Completed-feed persistence deployment

The job-count consistency update is now live. Public job catalogs persist in private job_feed_snapshot and are restored before refresh. Initial company batches are no longer published as complete HTTP feeds. The existing 1,103-job completed feed was preserved during rollout and restored immediately by the new process. SQLite and isolated PostgreSQL regression checks passed. No iOS redesign or new paid service was added. See Job-feed-consistency.md. Previous statements that no migration/redeploy was required refer to the earlier frontend-only publication check.
