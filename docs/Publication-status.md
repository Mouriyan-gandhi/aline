# Latest publication and hosting check — December 20, 2026

All latest application source is published on:
https://github.com/Harshit-OO7/Aline-Backend/tree/codex/supabase-render-20261219

The current deployed backend behavior revision is 0e7399e1999f09a4fa7bfabf70a7e301bdd6afdd, followed by documentation-only publication updates. The returning-login frontend revision is 2bf66521a4e540d2a1ee229567d27fb37110dca8. It contains the original company logos, certificate extraction, onboarding and returning-sign-in loading screen, >=80% green match badges, and standalone iPhone backend-address fix. The working source and origin branch were synchronized. All local runtime source files are tracked on that branch; source comparisons covered 1,177 tracked frontend/backend/test files.

The local iPhone signing team and development bundle identifier intentionally stay local. Xcode project object ordering and backend trailing newlines are not unpublished code changes. The published fixture runner supports the combined repository layout; the prepared ZIP uses the split layout. The same sample certificate PDFs are available in the repository's Tests/Fixtures and in the ZIP's sample-certificates directory.

Render: https://aline-backend-s4n8.onrender.com
Live backend commit: 0e7399e1999f09a4fa7bfabf70a7e301bdd6afdd
Live deploy: dep-dcjqr2rncjis73astqsg
Plan: Free; not suspended; auto-deploy off.
Verified health: HTTP 200, status ok, auth_mode supabase, data_store postgresql.

The job-count consistency backend update and its additive private snapshot table are deployed. The new process restored 1,103 jobs before refreshing. No further runtime deployment is pending for these changes. See Job-feed-consistency.md for the diagnosis and live verification.

Supabase Authentication settings returned HTTP 200 and Google is enabled. The user has confirmed real iPhone Google sign-in, including launching Aline from the Home Screen. This check did not modify credentials or user records.

## Remaining publication steps

Mouriyan-gandhi/aline main at the time of verification is 599628bf46548c3d8f1e1efd23505c2f8c495edd. PR #1 was merged before the latest frontend work; the later commits need a follow-up PR and merge. The GitHub integration previously denied follow-up PR creation with HTTP 403. No new PR or main-branch merge is claimed.

To review the latest source against Mouryan's main:
https://github.com/Mouriyan-gandhi/aline/compare/main...Harshit-OO7:Aline-Backend:codex/supabase-render-20261219?expand=1

Install the latest iPhone binary through Xcode: Aline Cloud → your iPhone → Command-R. A GitHub push updates source, not an already installed app. The most recent returning-sign-in behavior still needs a normal device acceptance run; focused auth/loading tests passed. No App Store or TestFlight distribution was performed.


## Interview catalogue update (2026-12-21)

Source commit `e87bb73264bd6516c30be3b3b06a18e9489983ff` was pushed to `codex/supabase-render-20261219`. It adds the MIT-attributed interview catalogue and data mappings with no changes to app view/theme source. Render deploy `dep-dckbs5dbedkc73a6iaag` is live. The 124 catalogue rows, 236 company associations, database privileges and HTTP health were verified; see Interview-catalog.md.
