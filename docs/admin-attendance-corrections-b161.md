# Build 161: attendance corrections in all duty states

- All administrators with café access can open Correct on a tracked attendance card: on duty, on break, checked out or auto checked out. They can adjust the roster shift and existing session check-in/checkout times, select the actual current duty state and set/clear a manual half-day.
- Changing a mistaken break or checkout to On duty clears the last session's checkout, not the original selfie or check-in. The original photo timestamp and every session's photo are preserved. A new actual return after a real break still uses the existing staff selfie flow.
- Corrections are atomic, require a reason, reject mismatched/stale timelines, out-of-day or overlapping times and future times, and preserve the before/after state in the audit log.
- The existing penalty policy is recalculated. In-progress sessions remain in-progress; completed sessions use the established completion function. Past days cannot be reopened; finalized/paid payroll and paid overtime lock tracked corrections. Existing untracked correction workflow is retained.
- No outlet policy or historic data is changed by the migration. Clove retains its live midnight cutoff.
