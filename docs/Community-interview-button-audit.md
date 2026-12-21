# Community and Interview button audit

## Reversible, immediate toggles

The previous in-flight guard ignored a second tap on an Interview Save/Upvote button. It has been replaced with a shared intent coordinator. Each tap immediately updates the selection and counter. While a request is pending, subsequent taps update the desired final state; successful acknowledgements are processed until the server matches that state. Opposing taps before a request starts can cancel without a POST. Errors trigger a safe read, never an automatic replay of an ambiguous toggle.

The same handling now covers Interview saves/upvotes, Community post likes/saves, comment/reply likes and company follow/unfollow. Independent actions update only their affected fields. Account generations isolate late responses. Saved and Following feeds use these live values. Company follow also works when its metadata has not loaded yet, without inventing a member count.

## Community actions

- Comments and replies appear immediately. The server response replaces the temporary ID while retaining pending likes and replies. Actions queued against a pending comment resolve to its confirmed ID. Failed creation removes the temporary row and safely reloads; requests are not replayed.
- Deleting a comment/reply updates the list immediately. A failed deletion reloads the server state. Deleting a still-pending comment does not cause it to reappear when creation is acknowledged.
- Share counters update immediately and reconcile from the response, retaining other pending shares. Both discussion-header and footer share buttons are connected. Native ShareLink presentation stays local and unchanged. Counts record the share action/opening, not proof that another app delivered a message.
- Follow/unfollow updates immediately, including before company metadata is available.
- Successful action responses no longer cause a full discussion GET. Initial feed detail loading is concurrent, bounded to four requests, and preserves feed order.
- Root comments now display newest first, matching the existing “Newest to oldest” label; replies remain chronological.
- Publish, Submit and Send show a small progress indicator inside the existing button while awaiting confirmation. Their normal text/icons, fonts, size, background and position remain the same. Drafts remain available if submission fails.

## Reporting

The former Report Comment/Reply actions only displayed a success claim. The user approved connecting them and replacing the confirmation copy. They now save a private record through the existing feedback API, containing the discussion ID, comment ID and a bounded content excerpt. Duplicate in-flight reports are suppressed; reports cannot be “toggled off.” The existing menu shows progress and the existing alert reports confirmed success (“Your report has been submitted.”) or failure. A late result after account change cannot show a confirmation in the next session.

Reports are stored for manual team review in the existing private `feedback` table with category `Community report`. No automated moderation, review deadline, email or Slack notification is claimed or configured. No production schema/API change or Render redeploy is needed.

## Interview and navigation audit

| Action | Result/evidence |
| --- | --- |
| Save/unsave and upvote/remove | Immediate state, delayed reverse taps, cancelled-out rapid taps, fresh-model persistence, failure/lost-response recovery and account switching tested over HTTP. |
| Upvote Existing in duplicate-question flow | Ensures the vote is present; cannot accidentally remove an existing vote. Tested without an unnecessary POST. |
| Reveal/hide Hint, Approach, Solution | Existing local state actions tested both ways; no network wait. |
| Contribute question and Publish discussion | Existing POST/DTO flow verified by view-model tests; progress now visible while confirmation is pending. |
| AI solution | Existing generation/error/cancellation/private-persistence tests passed with controlled model responses. Hardware model availability remains device-specific. |
| Saved pages, company/role/topic selectors, search/filter/clear | Existing local handlers and live collections inspected; styles and routes retained. |
| Back/Home, previous/next, reply focus, trending navigation, notification entry | Existing local actions inspected and retained; physical tap/navigation testing remains required. |
| Share buttons | Existing native ShareLink routes retained; action/counter pipeline tested. Actual system share-sheet interaction requires iPhone testing. |
| Report Comment/Reply | Real private storage verified in the disposable server, duplicate protection and failure verified; confirmation only after response. |

The original company selector and topic grid were compared byte-for-byte against the prior source and are unchanged. The prior phone-width/layout fix is retained. No typography, colors, margins or navigation redesign was introduced.

## Verification

Passed focused actual-Swift/HTTP Interview and Community action suites. Coverage includes rapid on/off taps during delayed requests, immediate saved/liked state, comments/replies and pending-ID actions, sharing, following with cold metadata, deletion before creation acknowledgement, durable reloads, reports, failure recovery, lost acknowledgements without replay, account isolation, and bounded concurrent reads. The Community fixture proved no detail GET on successful normal mutations and at most four concurrent initial detail requests.

Existing view-model HTTP, request-state and on-device-AI regression suites passed. Services/models/viewmodels and representative button callback closures typechecked for the iOS Simulator target. The edited Community view passed Swift syntax parsing. Test fixtures use disposable local data and are not included in the Render Docker image.

Commands:

```
ALINE_SMOKE_ONLY=interview-actions <backend-venv-python> Aline-iOS/Tests/run_local_smoke.py
ALINE_SMOKE_ONLY=community-actions <backend-venv-python> Aline-iOS/Tests/run_local_smoke.py
```

Limits: these are real model/API and native compile checks, not automated taps on the user's iPhone. Native share sheets, keyboard focus and navigation still need a physical UI pass. If a create response is lost after the server commits, a safe read restores the posted content and the original draft is retained conservatively; no create POST is automatically replayed.

Open the prepared project, select **Aline Cloud** and the iPhone, then press **Cmd-R**. Tap each toggle on and off promptly, reopen Saved/Following, post/reply/delete a comment, open both share buttons and test reporting another account's comment. No account/onboarding reset is needed.
