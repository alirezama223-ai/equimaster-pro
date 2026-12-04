# SHABDIZ security hardening — verification plan

Scope: branch `security/shabdiz-hardening`. No production database or deployment changes are part of this work.

## Changes prepared

- Public pedigree visibility is limited to:
  - administrator-verified pedigree records;
  - the pedigree root linked to an active, non-expired horse listing;
  - the pedigree root linked to an active stallion profile;
  - sire/dam ancestors reachable from those public roots.
- Anonymous clients read only through `pedigree_horses_public`, a security-barrier view exposing the public pedigree fields needed by search/profile pages. It omits `created_by`, free-text `description`, and `external_reference`.
- Anonymous SELECT on the base `pedigree_horses` table is revoked; authenticated owner/admin workflows continue to use the base table under RLS.
- The visibility helper is executable by `anon` and `authenticated` because PostgreSQL checks function EXECUTE privileges when the public view is queried; it returns only a boolean visibility result.
- Authenticated creators retain read access to their own pedigree records.
- Existing administrator read/update policies and creator update policy are retained.
- Creating, updating, or deleting a breeding event now requires both:
  - the event's `created_by` to match the current user;
  - `can_manage_pedigree_horse_training(pedigree_horse_id)` to return true.

## Required database tests before production rollout

Run only against a disposable/staging database after the migration is reviewed.

| Case | Expected result |
|---|---|
| Anonymous reads a verified pedigree record | Allowed |
| Anonymous reads a record attached to an active, unexpired horse listing | Allowed |
| Anonymous reads an ancestor of a public listing/stallion/verified record | Allowed |
| Anonymous reads an unrelated, unverified user-created record through the public view | Denied / no row |
| Anonymous selects directly from the base `pedigree_horses` table | Permission denied |
| Anonymous calls `is_public_pedigree_horse(uuid)` as an RPC | Returns only whether the supplied UUID is in the public pedigree graph; it exposes no row fields |
| Anonymous selects `created_by`, `description`, or `external_reference` from the public view | Columns are not exposed |
| Signed-in creator reads their own unverified record | Allowed |
| Another signed-in user reads that unverified record | Denied |
| Admin reads any pedigree record | Allowed |
| Owner creates a breeding event for a horse they manage | Allowed |
| User creates an event for another user's horse while setting their own `created_by` | Denied |
| User updates their own event for a horse they no longer manage | Denied |
| User deletes their own event for a horse they no longer manage | Denied |
| User changes `created_by` to another user during update | Denied |

## Static review still required

- Confirm every public pedigree page and search path uses `pedigree_horses_public` and handles filtered results. The branch review also switched Stallion Match mare search, recommendation visibility checks, and pedigree-graph ancestor loading to the public projection; test these paths for both public verified records and a signed-in user's own private records.
- Verify the view owner is a trusted database role and that its predicate remains the only public/owner/admin row gate; do not mark the view `security_invoker` without redesigning base-table grants and RLS.
- Review whether `registration_number`, `normalized_name`, and the other projected fields are appropriate for public display in all supported countries.
- Confirm the helper `can_manage_pedigree_horse_training` remains aligned with the product's actual horse-management relationships.
- Run TypeScript/lint/build and the database tests above before considering a pull request ready.

## Not performed

- No migration has been applied to Supabase.
- No production data has been changed.
- No Vercel deployment or environment setting has been changed.
- No staging project has been created; this plan assumes no additional budget.

## Public pedigree projection permission checks

PostgreSQL requires the invoking role to have EXECUTE on functions referenced by a view, even when the view uses the owner's privileges for underlying relations. The public projection calls `is_public_pedigree_horse(uuid)`; therefore anonymous SELECT would fail if EXECUTE were revoked from `anon`.

The migration now explicitly grants this narrowly scoped predicate to `anon` and `authenticated`. It returns only a boolean indicating whether a supplied UUID belongs to the public pedigree graph; the public view already exposes that same membership by returning the corresponding row. The view no longer calls `is_admin()`, because the live database confirms that `anon` does not have EXECUTE on that function. Admin screens continue to use the protected base table and its existing admin RLS policy.

The public/owner projection must be tested with actual `anon` and `authenticated` JWT roles after migration:
- anonymous can SELECT public verified/listing/stallion roots and their ancestors through the view;
- anonymous cannot SELECT the base table;
- anonymous cannot see private user-created records or their private ancestors;
- authenticated owner can SELECT their own private rows through the view;
- admin can still read/update all rows through the base table;
- public view does not expose `created_by`, `description`, or `external_reference`.

Public breeding-candidate reads in `app/actions/breeding.ts` and `app/lib/breeding/candidate-search.ts` were also moved to `pedigree_horses_public`, so they continue to work after anonymous base-table SELECT is revoked.


## Safe rollout sequence — listing view recording

The legacy client-callable RPC must not be revoked in the same migration that introduces
the server-only replacement. Use this sequence to avoid a period where the currently
deployed app cannot record listing views:

1. Apply the additive database migrations, including creation of
   `record_listing_view_server`, while retaining the legacy RPC.
2. Deploy the application server action that calls `record_listing_view_server`.
3. Verify authenticated and anonymous listing views are recorded once, seller self-views
   are ignored, and 24-hour deduplication plus milestone notifications behave as expected.
4. Only after verification, apply
   `20261204220000_revoke_legacy_listing_view_rpc.sql` to revoke direct client execution
   of the legacy RPC.

Do not run step 1 or step 4 against production as part of this branch-only audit.


## Anonymous-view NULL identity guard

The owner branch of the public projection explicitly requires `auth.uid() is not null`
before comparing `created_by` with the current user. This prevents SQL's NULL equality
semantics from accidentally treating an anonymous caller as the owner of any row whose
`created_by` is NULL. A read-only check of the current production table found zero rows
with a NULL `created_by`, but the predicate is guarded for future data as well.


## Private training access after public pedigree restriction

The base-table SELECT policy also permits an authenticated user to read a private pedigree horse when `can_manage_pedigree_horse_training(id)` confirms a current management relationship. This preserves training workflows for horses linked to the user's own listing, stallion, or breeder relationship even when the horse is not a public root.

| Case | Expected result |
|---|---|
| Owner reads a private pedigree horse linked to their own listing | Allowed |
| Owner reads a private pedigree horse linked to their own stallion profile, including an inactive profile | Allowed |
| Breeder owner reads a horse linked to a stallion owned through their breeder relationship | Allowed |
| Unrelated authenticated user reads that private horse from the base table | Denied |
| Anonymous user reads that private horse from the public projection | Denied / no row |
| Training horse list and session detail can resolve the managed horse name | Allowed |

## Guest fingerprint secret and rate limiting

Guest listing-view fingerprints now use HMAC-SHA-256 with the server-only
`LISTING_VIEW_FINGERPRINT_SECRET`, rather than an unkeyed SHA-256 digest.
Configure this variable in the Vercel Preview and Production environments before
deploying the server action. Generate a value with:

```bash
openssl rand -hex 32
```

Use a different value for Preview and Production, keep it stable across all
instances in each environment, and never expose it through a `NEXT_PUBLIC_*`
variable or commit it to the repository. If it is missing or shorter than 32
bytes, guest view recording fails safely rather than falling back to an
unkeyed fingerprint. Rotating it changes guest fingerprints and resets the
effective 24-hour deduplication identity for guests.

A distributed rate limiter is not included in this branch: the repository does
not currently configure a shared Redis/Upstash/Vercel KV provider. Do not treat
the 24-hour deduplication as rate limiting. Add a shared provider-backed limiter
as a separate change once its service and credentials are selected; an
in-memory limiter is not suitable for serverless deployments.
