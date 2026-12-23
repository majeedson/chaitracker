# Build 160: projected lateness

- Flexible-duty cards keep their actual first check-in as duty start and show a separate amber late badge when the full-duty shortfall is projected to exceed the outlet's grace. The badge explicitly labels minutes as an estimate, not a finalized payroll penalty. Expected checkout and standalone projected shortfall text are removed from the card to reduce clutter.
- A loaded timeline's projection refreshes every 15 seconds while its card remains mounted; a data refresh is needed to reflect check-ins or break changes made on another device.
- Fixed-shift outlets, actual checkout cutoffs, half-day decisions, payroll, and overtime remain unchanged. The release migration updates only the version marker.
