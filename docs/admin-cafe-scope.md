# Cafe-scoped administrators — work in progress

**Build 152 candidate — not deployed.** The branch now includes the live scope assignment API, central scope resolution, restrictive policies, scoped RPCs, media guards and server-authoritative UI selectors. Do not merge or apply to production until the integration and regression tests pass and the remaining review is completed. Existing administrators retain all-café access until explicitly assigned. New administrators start with their chosen home café only. Neither login credentials nor role assignments are altered.

## Intended contract

- Super User retains full access and is the only actor who may assign administrator cafe scopes.
- Other admins can receive all cafes (including new ones) or one or more explicit cafe IDs.
- An explicit list does not expand when a cafe is added; home cafe is not a permission.
- Existing admins start with all cafes to prevent lockouts. New admin creation defaults to the selected home café and the Super User can adjust it.
- Roles, login visibility, staff module permissions, and PIN management are separate.
- Transfer partners may be named when needed; an admin may only manage the authorized side.
- The UI must not advertise a draft as enforced.

## Phase 1 (foundation, superseded by live activation migration)

- Private normalized draft tables with RLS enabled, no authenticated direct table grants.
- Super User-only authenticated functions to load and atomically replace draft assignments.
- Validation: administrator exists, is not archived or Super User; at least one valid cafe
  for selected mode; no explicit cafe list in all mode; duplicate IDs normalized.
- People > Admins editor, all-cafes checkbox, cafe checklist, explicit draft save and status.

## Enforcement review checklist (live schema audit, build 151; Build 152 candidate)

1. Create one authoritative scope resolver from active authenticated actor; use it in
   `private.can_operate_outlet`, `private.can_manage_outlet` and `private.can_use_summary`.
   Do not equate global admin role with unrestricted access. Do not accept arbitrary user IDs
   from clients to establish authorization. Ensure all-cafes preference and user status are
   checked at every request. Do not silently default failed scope lookups to global.
2. Review all RLS policy operations, including INSERT/UPDATE new row and DELETE old row.
   Direct admin bypasses exist for inventory_entries, outlet_items, purchase_orders,
   purchase_order_items, salary_payroll_audit, staff, staff_advance_requests,
   staff_shift_settings, users and extra_time_payments. Scope via trusted parent joins if
   no outlet_id exists. Preserve self/staff access and login-directory behavior.
3. Audit all exposed SECURITY DEFINER functions and nested private functions. In particular:
   business_dashboard (including null/all-cafes aggregates), salary/payroll estimates,
   context, audit, drafts/finalize and transfer payments; staff profile/roster/status/shift,
   employee documents/avatars, attendance calendar/correction and advances; credits actions
   with outlet IDs or existing record IDs; summary close/reopen/save and amount reads;
   low-stock and manual orders, vendor catalogue, purchase and stock save; transfer
   dispatch and receive. Resolve record IDs and payload IDs to trusted outlets rather than
   trusting a caller's selected cafe. Check both source and destination for staff relocation.
   Keep superuser-only account changes superuser-only.
4. Audit views, exposed schemas/grants, object storage paths and edge functions. Current
   attendance photo read policy permits authenticated users broadly; employee document/photo
   policies and signed URLs require scope review. Check all service-role edge paths and
   any existing stale sessions. Preserve anonymous login/onboarding behavior.
5. Filter allowed cafe choices in global desktop/mobile context selectors and each module's
   local selectors. Invalid cached contexts must be cleared. All-cafes dashboard aggregates
   must include only assigned cafes, not rely on front-end filtering. Cross-cafe navigation
   must reject disallowed targets. Keep transfer partner directory separate from cafe permissions.
6. The activation migration and new UI are staged; integration tests use a schema-only PGlite fixture. Verify all negative tests, real schema deployment and UI regressions before enabling production scope.

## Acceptance tests

- Super User can read and save a draft for ordinary admins; cannot scope own account.
- Ordinary admin, staff, active/inactive and anonymous users cannot invoke draft setters/getters.
- Unknown cafe, empty selection, null, inconsistent mode rejected; duplicates normalized.
- Selected admin can read/write assigned cafe A; direct REST calls and all RPCs reject cafe B,
  including guessed record IDs, falsified payload IDs, nested records, storage paths and
  cross-cafe operations; null-aggregate scope only includes A.
- Multi-cafe admin can operate A+B but not C; global admin can access all including new cafe D;
  modifying a scope takes effect without relying on browser state.
- Staff and manager access and onboarding remain unchanged; login and PIN reset regression;
  payroll save/finalize, attendance, dashboard, transfers, credits, orders, purchases,
  cigarette module and stock workflows pass.
- No scope migration is production-ready until database execution, role-impersonated negative
  tests and UI tests pass. No production data or account permissions changed by this work.
