# Job feed consistency fix

## Diagnosis

The live feed was held only in process memory. Render Free stops idle instances; the old process lost its catalog. On a fresh scrape, publish_initial_jobs made the first completed company's jobs available before the full registry scrape finished. Both jobs and recommendation requests could use that partial catalog, and the app correctly finished its loader for the incomplete HTTP response. An app could retain a 102-job batch even after the server had grown past 1,000 jobs.

During diagnosis, the live server reported 1,103 jobs from 460 registered boards and a completed scrape. Prior logs showed completed catalogs around 1,000–1,200 jobs and process shutdowns. This supports the startup-batch explanation; a screenshot/account-specific filter audit was not performed. Counts can still legitimately change with open roles, source availability, account preferences and recommendation scores. Green badge coloring at >=80% is separate from the existing Recommended grouping cutoff (>85%).

## Backend change

A private job_feed_snapshot table stores one completed catalog, its company groups, failed-source streaks and completion time in the existing database. It uses the existing PostgreSQL/SQLite connection layer and bound parameters. PostgreSQL initialization revokes direct client access and enables RLS for the new table too.

Startup restores that complete snapshot before refreshing sources. Refresh keeps the prior completed feed visible until the entire refresh finishes and the replacement is persisted. The initial per-company publication path is removed. First-ever startup without a stored snapshot waits for the complete scrape; failures are retryable rather than a fake completed partial feed. A database write failure cannot replace the already published catalog.

Existing per-company failure retention is preserved, including failure streaks across restarts. Successful empty feeds remain valid and restorable, so genuinely closed/absent jobs are not fabricated. Source removals and subsequent successful refreshes can legitimately change the count. Public company diagnostics expose whether the catalog is complete and currently refreshing.

The iOS design, match thresholds and API response shapes for jobs/recommendations are unchanged. The app's existing progress gate now waits for a complete catalog response. No paid service is added. The snapshot contains public employer job data, not resume/account facts, and occupies space in the existing PostgreSQL allowance.

## Verification

The SQLite HTTP suite covers complete first-load waiting, restored snapshots, upstream failure retention, persistence failure preserving the previous catalog, genuine empty snapshots, and existing app contracts. PostgreSQL checks run only in isolated disposable schemas and include direct-client restrictions/RLS. No live account records are reset or rewritten by these tests.

Deployment and live/restart verification are recorded below after completion.

Pre-deploy validation: 23 SQLite HTTP tests passed. Five isolated PostgreSQL checks passed (four on the first pass; the timestamp round-trip assertion was adjusted for sub-millisecond driver precision and the remaining case rerun passed, including private-table/RLS checks). Job identities and payloads are preserved.

The first rollout bootstrapped 1,103 public jobs from the old server. Before/after company metadata confirmed the capture belonged to the same completed catalog; each job mapped unambiguously to a registered source and original job IDs were verified after database readback. No account/resume records were accessed. Legacy failure counters were not exposed by the old service, so that grace count begins anew for this initial bootstrap.

Live verification: backend revision 0e7399e1999f09a4fa7bfabf70a7e301bdd6afdd, deployment dep-dcjqr2rncjis73astqsg, reached live on December 20. The new process logged “Restored completed job feed: 1103 jobs.” /companies returned cache_complete=true, cache_refreshing=true and cache_job_count=1103 while refreshing; /health returned 200. A full /jobs request retained exactly the 1,103 captured job IDs, and health stayed 200 afterward. The new process therefore served the complete durable feed immediately instead of a small startup batch.
