-- Public pedigree projection: expose only the fields required by public
-- bloodline search/profile pages. The base table remains available to authenticated
-- owners/admins under RLS, but anonymous clients cannot select it directly.

create or replace view public.pedigree_horses_public
with (security_barrier = true)
as
select
  ph.id,
  ph.name,
  ph.normalized_name,
  ph.sex,
  ph.birth_year,
  ph.breed,
  ph.studbook,
  ph.registration_number,
  ph.color,
  ph.country,
  ph.sire_id,
  ph.dam_id,
  ph.verified,
  ph.created_at,
  ph.updated_at
from public.pedigree_horses ph
where
  public.is_public_pedigree_horse(ph.id)
  or (auth.uid() is not null and ph.created_by = auth.uid());

revoke all on public.pedigree_horses_public from public;
grant select on public.pedigree_horses_public to anon, authenticated;

-- PostgreSQL checks EXECUTE on functions referenced by a view against the
-- invoking role, even when the view itself uses the owner's table privileges.
-- Keep this narrowly scoped boolean predicate executable by anon so the public
-- projection can be queried. It reveals only the same public-membership bit
-- already observable by filtering this view on a known UUID.
grant execute on function public.is_public_pedigree_horse(uuid) to anon, authenticated;

-- The public app must read through the projection, not the base table.
revoke select on public.pedigree_horses from anon;

comment on view public.pedigree_horses_public is
  'Safe public/owner-scoped pedigree projection. Excludes creator IDs, free-text descriptions and external references.';
