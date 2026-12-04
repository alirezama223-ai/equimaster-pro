# SHABDIZ security hardening — verification plan

Scope: branch `security/shabdiz-hardening`. No production database or deployment changes are part of this work.

## Changes prepared

- Public pedigree visibility is limited to:
  - administrator-verified pedigree records;
  - the pedigree root linked to an active, non-expired horse listing;
  - the pedigree root linked to an active stallion profile;
  - sire/dam ancestors reachable from those public roots.
- Authenticated creators retain read access to their own pedigree records.
- Existing administrator read/update policies and creator update policy are retained.
- Creating or updating a breeding event now requires both:
  - the event's `created_by` to match the current user;
  - `can_manage_pedigree_horse_training(pedigree_horse_id)` to return true.

## Required database tests before production rollout

Run only against a disposable/staging database after the migration is reviewed.

| Case | Expected result |
|---|---|
| Anonymous reads a verified pedigree record | Allowed |
| Anonymous reads a record attached to an active, unexpired horse listing | Allowed |
| Anonymous reads an ancestor of a public listing/stallion/verified record | Allowed |
| Anonymous reads an unrelated, unverified user-created record | Denied |
| Signed-in creator reads their own unverified record | Allowed |
| Another signed-in user reads that unverified record | Denied |
| Admin reads any pedigree record | Allowed |
| Owner creates a breeding event for a horse they manage | Allowed |
| User creates an event for another user's horse while setting their own `created_by` | Denied |
| User updates their own event for a horse they no longer manage | Denied |
| User changes `created_by` to another user during update | Denied |

## Static review still required

- Confirm every public pedigree page and search path uses the expected Supabase client context and handles RLS-filtered results.
- Review whether the public pedigree fields exposed by the table are appropriate; the current RLS change is row-level and does not narrow columns on publicly visible records.
- Confirm the helper `can_manage_pedigree_horse_training` remains aligned with the product's actual horse-management relationships.
- Run TypeScript/lint/build and the database tests above before considering a pull request ready.

## Not performed

- No migration has been applied to Supabase.
- No production data has been changed.
- No Vercel deployment or environment setting has been changed.
- No staging project has been created; this plan assumes no additional budget.
