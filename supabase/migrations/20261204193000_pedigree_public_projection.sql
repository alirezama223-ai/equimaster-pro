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
  or ph.created_by = auth.uid()
  or (auth.uid() is not null and public.is_admin());

revoke all on public.pedigree_horses_public from public;
grant select on public.pedigree_horses_public to anon, authenticated;

-- Anonymous clients query the owner-controlled view only. Keep the helper
-- callable by authenticated sessions for the base-table RLS policy, but do not
-- expose it as an anonymous RPC boolean oracle.
revoke execute on function public.is_public_pedigree_horse(uuid) from anon;
grant execute on function public.is_public_pedigree_horse(uuid) to authenticated;

-- The public app must read through the projection, not the base table.
revoke select on public.pedigree_horses from anon;

comment on view public.pedigree_horses_public is
  'Safe public/owner-scoped pedigree projection. Excludes creator IDs, free-text descriptions and external references.';
