# Completion status and remaining access

Supabase URL/publishable key are configured in iOS. Database URI and backend admin secret are installed privately on Render. Coordinated Auth/data deletion is now implemented; the admin secret is used only by the backend. The deployment uses My Workspace and Render Free; opensync-api is untouched. Backend commit 2f00e6dbb0f46f9e0b85daf5496b77f826d51c48 is live on the existing deployment branch, main unchanged.

No additional secrets are needed to test email/password authentication, resume upload/parsing/matching, community, interview, profile, PDF export or account deletion. Actual Google/Apple login, recovery delivery and push need their external provider configuration. Exact steps are in Remaining-service-setup.md. The Apple screenshot showed Personal Team; confirm enrollment rather than assuming college email supplies capabilities.

The user confirmed the newest Xcode build launches. Actual iPhone AI generation and OCR still require device checks; the command-line services failed in this session. No desktop-control access was available, and every screen has not been clicked. AI test doubles are explicitly distinguished from actual generation.

Original uploads persist in private PostgreSQL BYTEA columns. Render Free may sleep, delaying feeds/deletion retries/push tasks. No paid resources enabled.
