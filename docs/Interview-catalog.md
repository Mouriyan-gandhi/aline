# Interview question catalogue

Aline now serves a pinned, attributed coding-practice catalogue through the existing Interview Questions API. The original All Companies sheet, topic grid, fonts, spacing, colors, navigation, question cards and solution panel are unchanged.

## Content and source

- 124 unique coding exercises, with 236 associations across 15 companies.
- Source: [kdn251/interviews](https://github.com/kdn251/interviews), pinned to `03fdcb2703ce72dc0606748733d0c13f09d41d21`.
- MIT license, Copyright (c) 2018 Kevin Naughton Jr. Full copyright/license text and the pinned solution-file URL appear in each solution and in `backend/catalog/LICENSE-kdn251-interviews.txt`.
- Exercise prompts were written for Aline. Copied upstream problem-statement comments are omitted from displayed solutions. Implementation code is retained from the licensed source.
- Company groupings reflect repository folders, not confirmed current interview reports or company endorsement. Facebook maps to Meta; Twitter maps to X (Twitter).
- The source does not provide interview roles, current frequencies or difficulty ratings. Software Engineer is a practice category, difficulty remains General, and current interview frequency is not invented.
- This source covers Array & DSA. Behavioral, distributed system design, other roles and other topic sections are not filled with unrelated or synthetic material. Companies without content still show their truthful zero count.
- Thirteen source files were excluded: three with Java syntax errors, four copies of a broken URL-key generator and six copies of a set implementation that violates its stated O(1) requirement. The exact exclusions are recorded in the catalogue JSON.
- These are Java reference solutions; some use online-judge helper types/APIs. Syntax was checked, not every algorithm exhaustively proved or executed. No AI call is needed to reveal an imported solution.

## Data behavior

Each exercise has one stable ID, even when associated with multiple companies. General practice therefore shows it once; company filters match normalized associations. The original company grid order is retained and additional source companies are appended using the same component.

Startup imports the bundled catalogue transactionally. There are no GitHub calls on the user's request path. A content hash makes unchanged imports a no-op. Changed imports preserve IDs, saves, votes and private AI notes. No user-contributed question or discussion is overwritten, and no fake interview experiences are created. Removed upstream entries are retained until an explicit migration reviews saved-question impact.

New private PostgreSQL tables: `interview_catalog_sources`, `interview_catalog_entries`, `interview_question_companies`. They inherit startup's RLS and direct-client privilege revocation. The system catalogue owner is separate from authenticated users.

## Verification

- 23 existing HTTP integration tests passed.
- Five catalogue HTTP/SQLite tests passed: integrity and attribution, exact company filtering and deduplication, reimport preservation/account isolation, invalid import rejection, coexistence with user content.
- Actual Swift services/models/viewmodels compiled and passed a local HTTP smoke test, including decoding, imported-versus-community classification, original company order, company/general wizard filters, saves, votes and non-AI solution reveal.
- iOS Simulator target typecheck passed for services/models/viewmodels. No view/theme files were modified.
- All five catalogue contracts also passed against isolated Supabase PostgreSQL schemas (132.4 seconds). The new tables had RLS enabled; each disposable schema was removed after testing.
- Source commit `e87bb73264bd6516c30be3b3b06a18e9489983ff` is live on the existing Render free service. Deploy: `dep-dckbs5dbedkc73a6iaag`.
- Live checks verified all 124 exercise prompts/answers against the bundled snapshot, 236 company associations, 15 companies, RLS on all three new tables, no direct schema access for anon/authenticated clients, HTTP health 200 and the provenance fields in the deployed API schema.

Reproduce the focused Swift test with `ALINE_SMOKE_ONLY=interview-catalog <backend-venv-python> Aline-iOS/Tests/run_local_smoke.py`. Backend test: `PYTHONPATH=backend python -m unittest discover -s tests -p test_interview_catalog.py -v`.

Build tooling is in `tools/build_interview_catalog.py`. It verifies pinned Git blob hashes, removes comments without corrupting literals, checks Java syntax using build-only tree-sitter dependencies, applies reviewed exclusions and builds the bundled JSON. A new upstream revision requires source/license/content review. It does not execute upstream scripts.

## Test in Xcode

Open the prepared project and run **Aline Cloud**. In Community → Interview Questions:

1. Open All Companies. The original three-column grid remains. Amazon, Google, Meta and other supported companies now have real counts.
2. Choose Amazon → Software Engineer → Array & DSA → View Questions. Open a question and reveal its reference solution.
3. Save it, switch company/general filters, then open Saved Questions; it remains saved under the same ID.
4. For general practice, choose Array & DSA and use the existing Skip controls for role/company. Shared exercises appear once.
5. Check an unsupported company or Behavioral: it should remain empty rather than display fabricated data.

Normal Xcode build, simulator/device visual inspection and final tap-through remain acceptance checks on the user's Mac. This session verified the real data/viewmodel flow, not a GUI device run.

## Verified live company counts

- Adobe: 2
- Airbnb: 9
- Amazon: 24
- Apple: 2
- Bloomberg: 6
- Google: 57
- LinkedIn: 21
- Meta: 62
- Microsoft: 9
- Palantir: 2
- Snapchat: 3
- Uber: 25
- X (Twitter): 11
- Yahoo: 2
- Yelp: 1

## Follow-up: results width correction

Long imported company labels exposed an existing fixed-width pill layout bug on the real phone. Interview-layout-fix.md documents the correction: labels now fit the card and the wizard is bounded to the available screen width. This follow-up changes only those constraints; original typography, margins, colors, selector grids and navigation actions remain the same. Native SwiftUI regression checks passed for 126 cards at four phone widths and two text sizes.
