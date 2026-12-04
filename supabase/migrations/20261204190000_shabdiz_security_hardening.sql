-- SHABDIZ security hardening:
-- 1) Limit public pedigree reads to verified horses, public marketplace roots,
--    and their ancestors. Preserve private access for a creator and admins.
-- 2) Require management rights over the horse when creating/updating breeding events.
--
-- This migration is prepared on the security/shabdiz-hardening branch only.
-- It has NOT been applied to the production Supabase project.

create or replace function public.is_public_pedigree_horse(p_pedigree_horse_id uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  with recursive public_roots(id) as (
    select ph.id
    from public.pedigree_horses ph
    where ph.verified = true

    union

    select hl.pedigree_horse_id
    from public.horse_listings hl
    where hl.pedigree_horse_id is not null
      and hl.status = 'active'
      and hl.listing_expires_at is not null
      and hl.listing_expires_at > now()

    union

    select s.pedigree_horse_id
    from public.stallions s
    where s.pedigree_horse_id is not null
      and s.status = 'active'
  ),
  public_ancestry(id) as (
    select id from public_roots

    union

    select parent.parent_id
    from public_ancestry ancestry
    join public.pedigree_horses horse on horse.id = ancestry.id
    cross join lateral (
      values (horse.sire_id), (horse.dam_id)
    ) as parent(parent_id)
    where parent.parent_id is not null
  )
  select exists (
    select 1
    from public_ancestry ancestry
    where ancestry.id = p_pedigree_horse_id
  );
$$;

-- This predicate reveals only whether a pedigree record belongs to the public
-- pedigree graph; it does not return record contents.
revoke all on function public.is_public_pedigree_horse(uuid) from public;
grant execute on function public.is_public_pedigree_horse(uuid) to anon, authenticated;

drop policy if exists "Public can read pedigree horses" on public.pedigree_horses;
drop policy if exists "Public can read publicly visible pedigree horses" on public.pedigree_horses;

create policy "Public can read publicly visible pedigree horses"
on public.pedigree_horses
for select
to anon, authenticated
using (public.is_public_pedigree_horse(id));

drop policy if exists "Creators can read own pedigree horses" on public.pedigree_horses;
create policy "Creators can read own pedigree horses"
on public.pedigree_horses
for select
to authenticated
using (created_by = (select auth.uid()));

-- Keep the existing creator-update and admin policies intact.
-- The owner predicate is intentionally separate from public visibility.

drop policy if exists horse_breeding_events_owner_insert on public.horse_breeding_events;
create policy horse_breeding_events_owner_insert
on public.horse_breeding_events
for insert
to authenticated
with check (
  created_by = (select auth.uid())
  and public.can_manage_pedigree_horse_training(pedigree_horse_id)
);

drop policy if exists horse_breeding_events_owner_update on public.horse_breeding_events;
create policy horse_breeding_events_owner_update
on public.horse_breeding_events
for update
to authenticated
using (
  created_by = (select auth.uid())
  and public.can_manage_pedigree_horse_training(pedigree_horse_id)
)
with check (
  created_by = (select auth.uid())
  and public.can_manage_pedigree_horse_training(pedigree_horse_id)
);

drop policy if exists horse_breeding_events_owner_delete on public.horse_breeding_events;
create policy horse_breeding_events_owner_delete
on public.horse_breeding_events
for delete
to authenticated
using (
  created_by = (select auth.uid())
  and public.can_manage_pedigree_horse_training(pedigree_horse_id)
);

notify pgrst, 'reload schema';
