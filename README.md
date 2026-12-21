# Aline — integrated iOS app and backend

This branch contains the current prepared SwiftUI frontend in `Aline-iOS/` and the FastAPI backend in `backend/`. It includes real Supabase authentication/persistence and the resume, matching, community and notification integration. The app design is preserved.

## Run the full app from GitHub

```sh
git clone --branch codex/supabase-render-20261219 https://github.com/Harshit-OO7/Aline-Backend.git
cd Aline-Backend
open Aline-iOS/Aline.xcodeproj
```

Choose **Aline Cloud**, select an installed supported simulator or your iPhone, and press Command-R. Use a disposable email/password account to test. The original Mac's newest app build and launch were user-confirmed; a new Mac still needs its own build/device signing setup. No ZIP or backend admin credentials are needed to use the shared hosted API.

Backend: https://aline-backend-s4n8.onrender.com . Render Free can sleep, so the first request may take time. The iOS bundle contains public service configuration only. Private database/admin credentials stay on the server. Do not commit environment files, signing keys, databases or personal documents.

For an existing clone:

```sh
git fetch origin
git switch codex/supabase-render-20261219
git pull --ff-only
```

Mouryan can also fetch the source branch into his existing repository clone using a separate remote:

```sh
git remote add harshit https://github.com/Harshit-OO7/Aline-Backend.git
git fetch harshit
git switch --track harshit/codex/supabase-render-20261219
```

Use the first clone command for the simplest independent checkout. Private repositories require collaborator access.

## Current behavior and limitations

- Supabase email/password login, Keychain/refresh and backend bearer-derived account ownership are connected. Email confirmation is disabled for development.
- Private PostgreSQL stores account data and original uploaded bytes (BYTEA). Local SQLite is available for fixtures; Render does not rely on ephemeral disk for account persistence.
- PDF/DOCX resume analysis supplies structured facts and selected-master job matching. Imported resumes open in the editor; tailoring creates a separate copy. User-entered profile facts are preserved.
- PDF export uses real resume facts. Persistent notification reads and real opportunity events are connected. Account deletion coordinates Auth and app data with durable retries.
- On-device AI editing is implemented, but actual generation still needs a compatible iPhone acceptance test. Real command-line generation/OCR failed in this environment; injected AI and text-PDF/DOCX tests passed.
- Google/Apple provider login, password recovery delivery and remote push need external setup. APNs is gated off. Free web-process tasks cannot guarantee always-on push delivery.
- Certificate attachments now support local PDF/image autofill for identifiable title, issuer, issue date and credential URL. Typed fields are protected; review before Save. See [certificate extraction](docs/Certificate-extraction.md) for supported patterns, limits and pending device/release checks.

See [feature audit](docs/feature-audit.md), [remaining service setup and device checks](docs/Remaining-service-setup.md), and [deployment evidence](docs/Render-deployment.md). No claim is made that every screen or external provider has been interactively verified.

## Backend development and tests

```sh
python3 -m venv .venv
.venv/bin/pip install -r backend/requirements.txt
PYTHONPATH=backend .venv/bin/python -m unittest discover -s tests -v
```

PostgreSQL checks require an explicit `ALINE_TEST_POSTGRES_URL` and use disposable schemas. Do not point destructive ad-hoc tests at live user data. For local API development configure the required environment privately and run uvicorn from backend; Aline Local targets http://127.0.0.1:8000 for a Mac simulator. A phone cannot use the Mac through its own localhost.

On a Mac with the required Xcode frameworks, run the Swift fixture suites with:

```sh
.venv/bin/python Aline-iOS/Tests/run_local_smoke.py
```

The runner uses a disposable local fixture server. Validation before this publication: 20 local backend tests, six isolated PostgreSQL checks, eight Swift suites, native service typechecks, template fixture checks, and live source/matching/isolation/deletion checks passed. Newest Xcode build/launch was user-confirmed.

## Review and deployment

PR #1 (https://github.com/Mouriyan-gandhi/aline/pull/1) was merged on December 20. The onboarding-loading update is a later commit on Harshit's integration branch and needs its own follow-up PR; it is not included in the already merged PR. This publication does not change Mouryan's main.

The hosted backend currently runs commit 0e7399e from this integration branch. Automatic deployment is disabled. This frontend/docs publication does not deploy a new backend or switch the service repository/branch. No paid resources were enabled.


The focused certificate suite passed with an actual synthetic text PDF. Real image OCR remains a device check because Vision is unavailable in this command-line session. This update has no backend changes and does not deploy a new service.


Original company logos now cover 420 of 422 registry companies; Silicon Labs (written permission needed), Falcon (identity unverified), and unknown names use a neutral building symbol. Generated monograms are removed. The update is local/offline and preserves card layout. See [badge implementation and validation](docs/Company-badges.md).

Initial dashboard entry after sign-in or onboarding now displays the approved merging-card loading screen and opens Discover only after the real opportunity array commits. The progress bar reaches 100% on success, with failure/retry and Reduce Motion support. See [onboarding preparation](docs/Onboarding-loading.md). Existing dashboard design is preserved; this newest complete app still needs a normal Xcode build/device check.

Completed job feeds now persist in PostgreSQL and are restored before refresh, preventing small cold-start batches from replacing the full catalog. The backend-only fix is deployed on Render Free. See [job-feed consistency](docs/Job-feed-consistency.md).
