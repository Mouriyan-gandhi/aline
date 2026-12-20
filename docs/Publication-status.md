# Latest publication and hosting check — December 20, 2026

All latest application source is published on:
https://github.com/Harshit-OO7/Aline-Backend/tree/codex/supabase-render-20261219

The checked application revision is 2bf66521a4e540d2a1ee229567d27fb37110dca8, followed only by the publication-audit metadata/documentation commit. It contains the original company logos, certificate extraction, onboarding and returning-sign-in loading screen, >=80% green match badges, and standalone iPhone backend-address fix. The working source and origin branch were synchronized. All local runtime source files are tracked on that branch; source comparisons covered 1,177 tracked frontend/backend/test files.

The local iPhone signing team and development bundle identifier intentionally stay local. Xcode project object ordering and backend trailing newlines are not unpublished code changes. The published fixture runner supports the combined repository layout; the prepared ZIP uses the split layout. The same sample certificate PDFs are available in the repository's Tests/Fixtures and in the ZIP's sample-certificates directory.

Render: https://aline-backend-s4n8.onrender.com
Live backend commit: 2f00e6dbb0f46f9e0b85daf5496b77f826d51c48
Live deploy: dep-dcjc12jtqb8s73c03b60
Plan: Free; not suspended; auto-deploy off.
Verified health: HTTP 200, status ok, auth_mode supabase, data_store postgresql.

All backend files except deployment documentation match the live revision. No runtime backend change or schema migration is pending, so another deployment is unnecessary for the latest frontend updates.

Supabase Authentication settings returned HTTP 200 and Google is enabled. The user has confirmed real iPhone Google sign-in, including launching Aline from the Home Screen. This check did not modify credentials or user records.

## Remaining publication steps

Mouriyan-gandhi/aline main at the time of verification is 599628bf46548c3d8f1e1efd23505c2f8c495edd. PR #1 was merged before the latest frontend work; the later commits need a follow-up PR and merge. The GitHub integration previously denied follow-up PR creation with HTTP 403. No new PR or main-branch merge is claimed.

To review the latest source against Mouryan's main:
https://github.com/Mouriyan-gandhi/aline/compare/main...Harshit-OO7:Aline-Backend:codex/supabase-render-20261219?expand=1

Install the latest iPhone binary through Xcode: Aline Cloud → your iPhone → Command-R. A GitHub push updates source, not an already installed app. The most recent returning-sign-in behavior still needs a normal device acceptance run; focused auth/loading tests passed. No App Store or TestFlight distribution was performed.
