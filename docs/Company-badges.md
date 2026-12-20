# Original company logos

The shared company badge uses bundled original company artwork across Discover, job details, community, opportunity notifications and company-tailored resume cards. Card dimensions, layout, styling and navigation are unchanged. Generated monograms and colored initial tiles have been removed.

Coverage: 420 of the 422 unique names in the supplied backend registry have original logos. TCS and Infosys are also included (Wells Fargo is already in the registry), giving 422 new unique logo assets. Existing bundled logos for other companies remain available. Unknown future names use a neutral building symbol, with no substring-based brand guessing.

Two registry entries intentionally remain neutral:

- Silicon Labs: its published trademark guidelines require written authorization; the user confirmed permission is not available and approved a neutral symbol.
- Falcon: its inactive Lever board does not establish which Falcon company it represents. Await a verified employer website before assigning artwork.

Public GitHub collections supplied 209 selected assets; the others came from employer career pages, company sites, official-domain favicons and identified brand profiles. Source URLs, pinned repository commits, image hashes and transformation notes are in Company-logo-sources.json and Aline-iOS-integrated/ThirdParty/CompanyLogos/sources.json. Collection licenses and attribution notes are included in ThirdParty/CompanyLogos. Brand ownership and usage restrictions still apply; public availability does not grant blanket trademark authorization or guarantee App Store approval.

Original colors and aspect ratios are preserved; empty margins were cropped and images fitted into 256px PNGs. White artwork uses a dark backdrop where needed. Some employer-provided source images are low resolution, and some registry labels use legacy brands; refresh those when better verified sources become available. No runtime logo requests, tracking, paid services or credentials were added.

Visual review rejected customer logos and recruiting banners returned by some pages. It also found that the backend's Astera Labs entry points to Astera Institute's Ashby board. The displayed Astera Labs artwork is corrected, but that job-source identity requires a separate backend audit; job feeds were not modified in this image update.

Validation: identity tests check every source-manifest entry against its exact bundled mapping, both held companies, aliases and unrelated-brand isolation. PNG dimensions, hashes and asset references were checked. The actual shared badge typechecks for the iOS Simulator target. A normal Xcode build and in-app visual check of this newest asset update are still required; standalone checks do not establish that every screen was exercised.

Open Aline.xcodeproj, select Aline Cloud, and press Command-R. Browse job cards and confirm the company artwork appears; unknown companies and the two holds should show the building symbol.
