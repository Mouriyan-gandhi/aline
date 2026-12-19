# Company logos and fallback badges

All company-name badges use the same local component across Discover cards, job details, community, opportunity notifications and company-tailored resume cards. Existing sizes, card layout, borders and navigation are preserved.

The app uses an existing bundled logo only for an explicit normalized company-name/alias match, and only if the image actually loads. Case, punctuation and trailing legal suffixes are normalized. Unrelated substring matches were removed: Solace does not inherit Ola, Metabase does not inherit Meta, Morgan Stanley does not inherit JPMorgan, and Credit Suisse does not inherit CRED.

Companies without a matching bundled logo get a readable monogram (for example MS for Morgan Stanley, BNY for BNY Mellon) on a stable color from the existing app palette. A missing/empty company name gets Apple's building symbol. These fallback marks are identity aids, not claims to be official brand logos. No new logos were downloaded and there are no remote image/tracking requests or new credentials/services.

Checks passed: all 422 current registry company names resolve to a brand mapping or nonempty monogram; all 53 bundled logo catalogs reference existing nonempty images; alias/false-match/Unicode/palette checks pass; the actual shared badge typechecks for the iOS Simulator target. A native render of that same component was visually checked at 20, 40 and 68 points and in the circular format. The full newest app still needs a normal Xcode build/visual check; a standalone component render is not a claim that every screen was clicked.

CompanyIdentity.swift owns normalization/aliases/initials. CompanyLogoBadge in AlineComponents.swift handles asset availability, rendering and VoiceOver company labels. Add a verified bundled asset and explicit alias when adding another official logo; unmatched companies remain covered automatically.
