-- Restore authenticated owner backfill RPCs safely.
-- The live functions are SECURITY DEFINER but currently not executable by
-- authenticated users, even though the app calls them. Harden ownership checks
-- before granting the intended authenticated-only access.

alter function public.backfill_listing_pedigree_horse(uuid)
  set search_path = pg_catalog, public;
alter function public.backfill_stallion_pedigree_horse(uuid)
  set search_path = pg_catalog, public;

create or replace function public.find_or_create_pedigree_horse(
  p_name text,
  p_sex text,
  p_birth_year integer,
  p_breed text,
  p_color text,
  p_country text,
  p_user_id uuid,
  p_sire_id uuid default null,
  p_dam_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
declare
  v_id uuid;
  v_normalized text;
begin
  v_normalized := public.normalize_pedigree_name_sql(p_name);
  if v_normalized = '' then
    return null;
  end if;

  v_id := public.find_pedigree_match(p_name, p_sex, p_birth_year);
  if v_id is not null then
    -- Never let one account's backfill mutate another account's
    -- unverified pedigree record. Create a separate record instead.
    update public.pedigree_horses
    set
      sire_id = coalesce(sire_id, p_sire_id),
      dam_id = coalesce(dam_id, p_dam_id)
    where id = v_id
      and verified = false
      and created_by = p_user_id;

    if found then
      return v_id;
    end if;
  end if;

  insert into public.pedigree_horses (
    name,
    normalized_name,
    sex,
    birth_year,
    breed,
    color,
    country,
    sire_id,
    dam_id,
    created_by,
    verified
  )
  values (
    trim(p_name),
    v_normalized,
    coalesce(nullif(p_sex, ''), 'unknown'),
    p_birth_year,
    nullif(trim(coalesce(p_breed, '')), ''),
    nullif(trim(coalesce(p_color, '')), ''),
    nullif(trim(coalesce(p_country, '')), ''),
    p_sire_id,
    p_dam_id,
    p_user_id,
    false
  )
  returning id into v_id;

  return v_id;
end;
$function$;

-- Reassert that the internal helper is not directly callable by app roles.
revoke all on function public.find_or_create_pedigree_horse(
  text, text, integer, text, text, text, uuid, uuid, uuid
) from public, anon, authenticated;

-- The RPCs verify auth.uid() and ownership (or admin status) internally.
-- They are required by the existing authenticated app backfill flow.
grant execute on function public.backfill_listing_pedigree_horse(uuid)
  to authenticated;
grant execute on function public.backfill_stallion_pedigree_horse(uuid)
  to authenticated;

notify pgrst, 'reload schema';
