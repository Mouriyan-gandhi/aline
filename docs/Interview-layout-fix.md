# Interview results width correction

The imported company labels exposed a pre-existing layout constraint: every metadata pill in `InterviewQuestionItemCard` used `fixedSize(horizontal: true)`. A shared question's combined company label could make the card wider than the phone. The results stack then displaced the header and navigation buttons beyond the visible screen.

The fix lets the existing one-line pill labels truncate to available space, prioritizes the role/topic labels, and constrains the wizard root to its available safe-area size. Fonts, colors, 24-point side margins, card styling, company selector grid, topic grid and button actions remain the same. Long labels are not removed from the underlying question or filters.

Verification:

- Reproduced with the actual shared card: a 342-point width proposal returned a 424-point card before the fix.
- Native SwiftUI renders now fit the proposal.
- The permanent regression test measures all 124 catalogue cards and two stress cases at 320/375/390/430-point phone widths, minus the existing margins, at two text sizes. All 3,024 layout measurements passed.
- The complete edited CommunityView.swift passed Swift syntax parsing.
- Run `python3 Aline-iOS/Tests/run_interview_layout.py` to reproduce; it extracts the actual app card rather than a mock implementation.

This is an iOS change. It requires rebuilding the prepared project using **Aline Cloud** and Cmd-R. No backend redeploy, account reset or onboarding reset is needed. Actual iPhone visual/navigation acceptance remains to be checked in Xcode; the automated checks are native layout measurements, not a device tap session.
