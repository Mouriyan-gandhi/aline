# Resume AI audit and approved message correction

## What was checked

Aline's resume optimization uses Apple's on-device Foundation Models via SystemLanguageModel.default. Each request checks the current availability; the app does not permanently cache an unavailable flag. Apple documents that model availability can temporarily be modelNotReady while assets download or the system finishes preparation. A later successful request is therefore possible. This does not prove the exact cause of the user's earlier iPhone error.

Apple reference: https://developer.apple.com/documentation/foundationmodels/detecting-available-apple-foundation-models

The audit found a confirmed messaging bug: both resume chat/tailoring error handlers prefixed every failure with “AI unavailable.” The generation layer also described any generation exception as a model/download availability problem. That included errors unrelated to readiness, and local reply-format/fact-validation failures could be labelled unavailable too.

The user approved correcting those messages while preserving the layout and Apply behavior.

## Implemented correction

- Actual unavailable/model-assets conditions retain appropriate readiness messages.
- Context length, rate limits, timeouts, unsupported language/locale, model refusal and busy/interrupted sessions receive request-specific messages.
- An unusable reply describes the reply problem; rejected unsupported facts retain their existing explanation.
- Unknown generation failures report that the request could not finish, without claiming model assets must be downloaded.
- Resume chat and tailoring display the accurate error text without a blanket unavailable prefix.

No automatic retry, external model provider, new paid service, resume auto-apply, UI layout change or generation-prompt rewrite was introduced. The failed request preserves the resume. Retrying is an explicit new user request and still checks current model availability.

## Evidence and limitations

The focused real-viewmodel suite passed with an injected generator: temporary model failure followed by recovery, malformed reply, busy session, missing assets, unknown failure, unsupported facts, explicit Apply, stale document/source guards, cancellation and private interview-answer persistence. The services/models/viewmodels typechecked for the iOS Simulator target.

A separate real-model probe used only a fictional Swift resume sentence. On this Mac, SystemLanguageModel reported available but the native generation call failed with FoundationModels.LanguageModelError (-1). This verifies neither success nor failure on the user's iPhone. Controlled generator tests establish application flow, not actual iPhone model quality, latency or availability. No personal resume was used in the probes.

Actual iPhone acceptance remains required. Install the update with Aline Cloud and Command-R. Select a short factual resume bullet, ask for clearer wording, review the suggestion and use Apply only if accurate. If the feature fails again, the new exact message will distinguish readiness, request and reply problems. Keep personal resume contents/passwords out of shared diagnostic recordings.

This frontend-only correction needs a new iPhone build; it does not require a Render deployment. The existing completed-feed backend deployment remains live.
