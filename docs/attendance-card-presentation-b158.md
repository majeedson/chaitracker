# Build 158 attendance cards

- Session lifecycle is the main badge: On duty, On break, Checked out (manual and resumable), Completed or Auto checked out. Arrival time and actual arrival lateness are separate from the recorded duty penalty.
- Active flexible shifts have no final attendance outcome until checkout; fixed shifts may show the existing arrival penalty. Manual checkout outcomes are marked provisional if the shift is still permitted to resume. Final outcome uses the stored attendance calendar and session results, not a new payroll formula.
- One in-card Details control reveals worked time, breaks, duty remaining/shortfall, a progress indicator, the original selfie timeline, admin corrections and the existing overtime calculator. Active totals are calculated from session timestamps when the card loads and when Details is opened, capped at café closing.
- The existing 15-minute grace, fixed/flexible rules, half-day, overtime, and all attendance/payroll records are unchanged. The session RPC returns policy metadata and whether the checkout is resumable; authorization is unchanged.
