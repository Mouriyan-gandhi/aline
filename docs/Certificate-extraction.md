# Certificate autofill

## Behavior

In Profile → Achievements → Certificates, choose Attach a file. The system file picker opens directly. After selection, the existing title, issuer, Date Earned and Credential URL fields are populated only when a supported value can be identified. There are no new permanent rows, screens or navigation paths. Unknown dates show Not set in the existing date control rather than falsely saving today's date. The date can still be selected manually.

Review/correct all fields before Save. Existing typed text, intentionally cleared fields and dates selected while reading are protected. Description/category are not guessed. Missing or conflicting details stay unset. Removing/replacing the attachment, dismissing the sheet or switching accounts prevents late results from applying. Unsaved staged bytes are removed when the editor closes. Extraction failure keeps the file attached and allows manual entry silently. Per the user's request there is no pre-upload confirmation dialog or extraction-failure popup. Save still controls the existing private cloud upload; extraction itself is local.

## Implementation

CertificateAnalysis.swift uses public Apple PDFKit, Vision and ImageIO APIs. Text PDFs are read locally; image-only PDFs and selected images use on-device Vision OCR. Images are downsampled and oriented using ImageIO. Bounds: 8 MiB, 5 PDF pages, 30k extracted characters. No document text is logged, sent to an AI provider or written to a separate extraction cache. No URL is followed for extraction.

The deterministic parser supports explicit course/title/issuer labels (including split lines), common completion wording, labelled issue/completion/award dates, and explicit HTTP(S) credential/verification links. Full English month-name dates, ISO dates and unambiguous numeric dates are supported. Partial dates, conflicting dates, future issue dates, expiry dates and ambiguous day/month order are not inferred. Labels/languages/layouts outside this parser's supported patterns may need manual input. This is best-effort autofill, not certificate authenticity/issuer verification.

Resume-like documents with multiple standard resume section headings and detected bundles/conflicting titles are not interpreted as a single certificate. This is a conservative heuristic, not a universal document classifier. HK_AMAZ.pdf is a resume, not an appropriate single-certificate fixture.

## Validation

The focused Swift suite passed against an actual generated text PDF, testing title/issuer/issue-date/URL, split labels, completion wording, conflicting facts, expiry/ambiguous/partial/invalid/future dates, resume/bundle rejection, invalid/oversize/too-many-page input and cancellation. It uses synthetic data with no network/personal documents. Generated image OCR attempted real Vision execution but was explicitly skipped after the command-line environment reported recognition unavailable. Real scan/image OCR still requires an iPhone test.

Native iOS service compilation, editor parsing and Xcode project/plist validation passed. An isolated actual-editor command-line typecheck was blocked by this session's SwiftUI macro service sandbox error. The user subsequently confirmed the full certificate-feature build succeeds in normal Xcode. Rebuild once more for the requested popup removal, attach a real text certificate and then a scan/image, review corrections and Save/reopen to verify persistence.

To run just the focused suite on a Mac:

```sh
xcrun swiftc -parse-as-library -module-cache-path /tmp/aline-certificate-modules Aline-iOS/Aline/Services/CertificateAnalysis.swift Aline-iOS/Tests/CertificateAnalysisSmoke.swift -o /tmp/aline-certificate-smoke
/tmp/aline-certificate-smoke
```

The shared full Swift fixture runner also includes this suite. The packaged split-folder project uses Aline-iOS-integrated instead of Aline-iOS in the command above.

## Apple guidance and remaining release work

This feature uses user-selected file access, local processing and editable review before saving. The existing AttachmentStore balances scoped file access and keeps cloud upload behind Save. It requests no broad photo-library/camera access, tracking or unrelated permissions.

The app currently contains Terms/Privacy agreement copy but no working privacy-policy link was found in the supplied screens. Before App Store submission, the team must provide a real accessible privacy policy in the app and App Store Connect, make privacy labels accurately reflect account-linked user documents and cloud processors, and confirm retention/deletion practices. This feature does not certify the entire app's compliance or guarantee App Review approval. Publishing a policy requires the team's actual organizational/contact/retention information; no policy URL was invented.

Sources checked:

- [App Review Guidelines §5.1](https://developer.apple.com/app-store/review/guidelines/#privacy)
- [Vision text recognition](https://developer.apple.com/documentation/vision/recognizing-text-in-images)
- [Security-scoped file access](https://developer.apple.com/documentation/foundation/nsurl/)


## Sample certificates

Three fictional sample PDFs are provided in sample-certificates/ in the source bundle and Aline-iOS/Tests/Fixtures/ in GitHub. They are clearly marked SAMPLE - NOT A REAL CREDENTIAL. Both text PDFs were tested against the actual extractor. Expected values: title iOS App Development Fundamentals, issuer Aline Demo Academy, credential URL https://example.test/verify/aline-sample-001. The standard PDF has issue date 19 December 2026; the No-Date PDF intentionally leaves it unset. The Scan PDF exercises device OCR, which remains unverified here. No sample represents a real institution or qualification.

They were copied to the booted iPhone 18 Pro simulator's Files / On My iPhone / Downloads / Aline Samples folder. If Files has an old listing open, close and reopen the picker. Start with Aline-Sample-Certificate.pdf.
