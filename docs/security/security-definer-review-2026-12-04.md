# SECURITY DEFINER review — 2026-12-04

Scope: read-only review of the live Supabase function catalog and the corresponding application call path. No production settings, data, or functions were changed.

## Executive summary

The live project contains SECURITY DEFINER functions. A privilege check using PostgreSQL `has_function_privilege` found that, among the reviewed public-schema SECURITY DEFINER functions, the only function executable by the `anon` role is:

- `public.record_listing_view(uuid, uuid, text, text)`

Several functions are executable by `authenticated`; the reviewed implementations include caller/role checks or return only a management boolean. Most other SECURITY DEFINER functions are not executable by anon/authenticated and are trigger/internal functions.

## Findings

### 1. `record_listing_view` — public RPC can inflate view metrics

Severity: **Medium (integrity/abuse), not evidence of data exfiltration**

Observed controls:
- Requires an active listing.
- Rejects a signed-in caller who supplies another user's `p_viewer_id`.
- Rejects anonymous callers who supply any non-null `p_viewer_id`.
- Avoids duplicate authenticated views for the same viewer/listing over 24 hours.
- Avoids duplicate anonymous views for the same caller-supplied `p_ip_hash` + `p_user_agent` + listing over 24 hours.
- Uses a fixed `search_path = pg_catalog, public`.

Weakness:
- Anonymous callers can invoke the RPC directly and choose arbitrary `p_ip_hash` and `p_user_agent` values. They can rotate these values to bypass the deduplication check and inflate `horse_listings.view_count`, potentially triggering false view milestone notifications.
- The application server action computes a SHA-256 hash of the IP and normalizes the User-Agent, but those values are caller-controlled RPC parameters at the database boundary. The database cannot distinguish the server action from a direct anonymous RPC call.
- `app/actions/listing-views.ts` currently does not call the repository's in-memory `checkRateLimit` helper.
- `getClientIp()` takes the first `x-forwarded-for` value when present. Its trustworthiness depends on the hosting proxy overwriting/sanitizing that header; confirm this deployment behavior rather than assuming it.

Recommended remediation (not applied):
1. Route anonymous view recording through a server-controlled endpoint/function that derives client identity from trusted proxy metadata and applies rate limiting before invoking the database write.
2. Do not rely on client-supplied hash/user-agent as an anti-abuse identity. If the RPC remains publicly callable, treat anonymous metrics as best-effort only.
3. Consider a server-held HMAC key for pseudonymizing IP addresses instead of unsalted SHA-256, with retention/privacy review.
4. Keep authenticated viewer identity bound to `auth.uid()`.
5. Add tests for direct anonymous RPC abuse, repeated calls with rotating hashes, spoofed forwarded headers, seller self-views, and authenticated duplicate views.

Do not simply revoke anon EXECUTE without replacing the anonymous page-view path: the current server action uses the regular Supabase server client and needs anonymous database access for logged-out visitors.

## Other callable SECURITY DEFINER functions reviewed

The following authenticated-callable functions were checked at the database level:

- `ensure_user_subscription(uuid)`: requires requested user ID to equal `auth.uid()`, except service-role calls.
- `can_manage_pedigree_horse_training(uuid)` and `can_manage_pedigree_horse_traits(uuid)`: return whether the caller manages the supplied horse ID; no row data is returned.
- `can_manage_training_plan(uuid)`, `can_manage_training_plan_day(uuid)`, `can_manage_training_plan_week(uuid)`: check ownership of the related training plan.
- `save_training_plan_assignments`, `save_training_plan_structure`, `save_training_plan_full_state`: require authentication and ownership checks before modifying training-plan data.
- `get_moderation_listing_details`, `get_pending_moderation_listings`, `moderate_horse_listing`, `moderate_equimarket_listing`: check moderator/admin authorization before returning or changing moderation data.

No direct authorization bypass was identified in these reviewed function bodies. This is a code review, not an adversarial penetration test.

## Internal/trigger functions

The database ACL check showed the remaining reviewed SECURITY DEFINER functions are not executable by anon/authenticated. Two vaccination trigger functions use an empty search_path and schema-qualify their table/function references, which is a deliberate hardening pattern. Trigger-only functions should remain non-callable by application roles.

## Additional notes

- The SECURITY DEFINER warning count from the Supabase advisor is not equivalent to a list of exploitable vulnerabilities. The actual EXECUTE ACL and function body must be checked individually.
- Leaked-password protection is disabled in Supabase Auth. This is a configuration hardening item; enabling it requires a deliberate dashboard/config change and was not performed.
- No paid service, new Supabase project, production migration, or deployment was used.

## Status

Review only. No fix to `record_listing_view` has been applied. A safe remediation needs a trusted server-side identity/rate-limit design and verification of Vercel proxy header behavior before code changes.

## RLS advisor findings cross-check

The Supabase advisor also reported seven tables with RLS enabled but no policies:
`horse_listing_orders`, `listing_notification_jobs`, `mobile_devices`, `notification_worker_auth`, `push_delivery_diagnostics`, `security_audit_events`, and `user_roles`.

A direct PostgreSQL privilege check found no SELECT/INSERT/UPDATE grants for `anon` or `authenticated` on these tables. This is a fail-closed configuration, not a public-read exposure. `horse_listing_orders`, `listing_notification_jobs`, `notification_worker_auth`, `push_delivery_diagnostics`, and `security_audit_events` are accessible to `service_role` for SELECT where needed. `mobile_devices` and `user_roles` did not show a service-role SELECT grant in the checked ACL; their current access path should be confirmed before changing grants or policies. Do not add broad policies just to silence the advisor.
