# Interview Save and Upvote response fix

Live Render logs showed successful Save/Upvote POST requests followed by successful full question-bank GET requests. The app withheld all visible changes until both requests finished; the follow-up read alone took approximately 4–5 seconds in the observed sequence. Repeated taps could queue opposite toggle requests and leave the final state looking unchanged.

The app publishes the affected saved/upvoted state immediately inside the existing button animation. A follow-up replaced the original in-flight tap guard: each tap now reverses the visible state immediately, and serialized acknowledgements bring the server to the latest requested state. Opposing intents can coalesce; taps are never discarded. A full-bank reload is still avoided after success. Save and Upvote acknowledgements update only their own fields, preserving other pending changes. The existing button appearance and Saved Questions page use these same live model values.

A failed request restores the previous affected state, then performs a safe read. This also handles a response lost after the server committed: it never automatically repeats the toggle POST. Account-generation and operation tokens prevent stale acknowledgements or cleanup from affecting a new signed-in account.

No app view, font, layout, copy, navigation or production backend endpoint changed in this fix. The only backend-side file changed is the disposable local test server; it is not included in Render's Docker image.

## Verification

The focused actual-Swift-viewmodel/HTTP test passed:

- Immediate Saved/Upvoted state and Saved Questions membership before awaiting network completion.
- Rapid reverse taps during delayed responses are honored, with requests only as needed to reach the latest desired state.
- Save and Upvote both remain selected when used together.
- Fresh view models load persisted saved/voted state; removal persists as well.
- Successful writes remain successful even when unrelated bank reads are unavailable, with zero bank GETs on the success path.
- Failed writes roll back and safely refresh.
- Lost acknowledgements reconcile committed state without replaying POSTs.
- Signing out during an in-flight request cannot overwrite the next account's state.

Existing actual-viewmodel HTTP tests and request-state/error/cancellation tests passed. Services/models/viewmodels also typechecked for the iOS Simulator target.

Reproduce with `ALINE_SMOKE_ONLY=interview-actions <backend-venv-python> Aline-iOS/Tests/run_local_smoke.py`. This runs a disposable local server and does not use real credentials or user data. Runtime evidence is in `work/interview-actions-smoke.log`; production log details were inspected with account query values redacted and were not saved into the repository.

Open the prepared Aline.xcodeproj, select **Aline Cloud** and the iPhone, then press **Cmd-R**. In a question, Save should change to Saved immediately and Upvote should change its selection/count immediately. Reopen Saved Questions or relaunch to verify persistence. Physical iPhone tap verification remains the user's acceptance check; this session ran the actual Swift data flow with delayed/failing HTTP fixtures.

Latest follow-up: see Community-interview-button-audit.md for reversible rapid taps and the complete Community action pass, including approved report wiring.
