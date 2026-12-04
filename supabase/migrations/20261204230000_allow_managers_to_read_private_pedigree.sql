-- Preserve private training access for users who manage a horse through
-- an owned listing/stallion/breeder relationship, even when that horse is
-- not currently a public pedigree root.
--
-- The helper is SECURITY DEFINER and returns only a caller-specific boolean.
-- Public pedigree reads remain limited to the public projection.

drop policy if exists "Managers can read manageable pedigree horses" on public.pedigree_horses;
create policy "Managers can read manageable pedigree horses"
on public.pedigree_horses
for select
to authenticated
using (public.can_manage_pedigree_horse_training(id));

notify pgrst, 'reload schema';
