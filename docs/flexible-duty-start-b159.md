# Build 159 flexible duty start

- Session-tracked flexible outlets (Clove and Planet) display the earliest actual selfie session as duty start. The original roster shift remains on file and in admin details, including for early catering selection. Fixed outlets and old untracked historical records retain their scheduled shift display.
- Active flexible sessions show a projected full-duty checkout based on first check-in + required duty + elapsed break time, capped at the outlet closing timestamp. The projection assumes no additional breaks, or immediate return when on break, and updates on refresh or opening Details. It is an estimate, never a new checkout cutoff.
- Forecast compares possible worked minutes through closing against full duty and the existing grace. It neither assesses a new penalty nor changes half-day, overtime or actual checkout calculations. Completed sessions continue to use stored duty results.
- Build 159 changes frontend presentation only; the database migration advances the release marker.
