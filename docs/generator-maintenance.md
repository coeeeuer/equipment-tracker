# Generator maintenance: how it works and what is still open

Defined in `supabase/migrations/202611290003_generator_service_schedules_and_alerts.sql`.

## Behaviour
- Each generator has a row in `generator_service_schedules` (routine maintenance, 12 months or 500 hours).
- "Mark maintenance completed" inserts a `generator_maintenance` row with type `Preventive maintenance`. A database trigger then sets the next due date and hours and updates the generator's hour meter.
- A daily job (06:00 UTC) and any hour-meter change send an ntfy alert when a schedule is due. Each due schedule alerts once, until the next service resets it.

## Known gaps
- **New generators get no schedule.** Registering the P88-3 shows "Maintenance schedule unavailable" until a schedule row is added. The interval for that engine must be confirmed first, so none is auto-created.
- **The 500 h / 12 month interval for the P150-5 is unverified** against the FG Wilson manual.
- **Legacy alert objects are not in the repo:** `notify_new_fault()`, `send_daily_digest()`, the `faults_notify` trigger and the `equipment-daily-digest` job's original setup predate this repository.
- **The ntfy topic is a secret** (anyone who knows it can read or post alerts). It is kept out of this public repo; the migration uses a placeholder.
- Tables grant broad default privileges to the `anon` role. Row-level security blocks access today, but the grants should be tightened.
