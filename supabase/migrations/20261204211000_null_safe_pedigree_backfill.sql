-- Make the ownership comparisons NULL-safe before exposing the backfill
-- RPCs to authenticated users.

create or replace function public.backfill_listing_pedigree_horse(p_listing_id uuid)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
declare
  v_listing public.horse_listings%rowtype;
  v_sex text;
  v_birth_year integer;
  v_sire_id uuid;
  v_dam_id uuid;
  v_dam_sire_id uuid;
  v_subject_id uuid;
begin
  select *
  into v_listing
  from public.horse_listings
  where id = p_listing_id;

  if not found then
    return null;
  end if;

  if auth.uid() is null then
    raise exception 'authentication required';
  end if;

  if v_listing.user_id is distinct from auth.uid()
     and not public.is_admin() then
    raise exception 'not authorized to backfill this listing';
  end if;

  if v_listing.pedigree_horse_id is not null then
    return v_listing.pedigree_horse_id;
  end if;

  if trim(coalesce(v_listing.name, '')) = '' then
    return null;
  end if;

  v_sex := case v_listing.gender
    when 'Mare' then 'mare'
    when 'Stallion' then 'stallion'
    when 'Gelding' then 'gelding'
    else 'unknown'
  end;

  v_birth_year := extract(year from now())::integer - coalesce(v_listing.age, 0);

  if trim(coalesce(v_listing.sire, '')) not in ('', '—') then
    v_sire_id := public.find_or_create_pedigree_horse(
      v_listing.sire, 'stallion', null, null, null, null,
      v_listing.user_id, null, null
    );
  end if;

  if trim(coalesce(v_listing.dam, '')) not in ('', '—') then
    v_dam_id := public.find_or_create_pedigree_horse(
      v_listing.dam, 'mare', null, null, null, null,
      v_listing.user_id, null, null
    );
  end if;

  if trim(coalesce(v_listing.dam_sire, '')) not in ('', '—')
     and v_dam_id is not null then
    v_dam_sire_id := public.find_or_create_pedigree_horse(
      v_listing.dam_sire, 'stallion', null, null, null, null,
      v_listing.user_id, null, null
    );

    if v_dam_sire_id is not null then
      update public.pedigree_horses
      set sire_id = coalesce(sire_id, v_dam_sire_id)
      where id = v_dam_id
        and verified = false
        and created_by = v_listing.user_id;
    end if;
  end if;

  v_subject_id := public.find_or_create_pedigree_horse(
    v_listing.name,
    v_sex,
    v_birth_year,
    v_listing.breed,
    v_listing.color,
    v_listing.country,
    v_listing.user_id,
    v_sire_id,
    v_dam_id
  );

  if v_subject_id is not null then
    update public.horse_listings
    set pedigree_horse_id = v_subject_id
    where id = p_listing_id
      and pedigree_horse_id is null;
  end if;

  return v_subject_id;
end;
$function$;

create or replace function public.backfill_stallion_pedigree_horse(p_stallion_id uuid)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
declare
  v_stallion public.stallions%rowtype;
  v_birth_year integer;
  v_sire_id uuid;
  v_dam_id uuid;
  v_dam_sire_id uuid;
  v_subject_id uuid;
begin
  select *
  into v_stallion
  from public.stallions
  where id = p_stallion_id;

  if not found then
    return null;
  end if;

  if auth.uid() is null then
    raise exception 'authentication required';
  end if;

  if v_stallion.owner_id is distinct from auth.uid()
     and not public.is_admin() then
    raise exception 'not authorized to backfill this stallion';
  end if;

  if v_stallion.pedigree_horse_id is not null then
    return v_stallion.pedigree_horse_id;
  end if;

  if trim(coalesce(v_stallion.name, '')) = '' then
    return null;
  end if;

  v_birth_year := v_stallion.birth_year;

  if trim(coalesce(v_stallion.sire, '')) not in ('', '—') then
    v_sire_id := public.find_or_create_pedigree_horse(
      v_stallion.sire, 'stallion', null, null, null, null,
      v_stallion.owner_id, null, null
    );
  end if;

  if trim(coalesce(v_stallion.dam, '')) not in ('', '—') then
    v_dam_id := public.find_or_create_pedigree_horse(
      v_stallion.dam, 'mare', null, null, null, null,
      v_stallion.owner_id, null, null
    );
  end if;

  if trim(coalesce(v_stallion.dam_sire, '')) not in ('', '—')
     and v_dam_id is not null then
    v_dam_sire_id := public.find_or_create_pedigree_horse(
      v_stallion.dam_sire, 'stallion', null, null, null, null,
      v_stallion.owner_id, null, null
    );

    if v_dam_sire_id is not null then
      update public.pedigree_horses
      set sire_id = coalesce(sire_id, v_dam_sire_id)
      where id = v_dam_id
        and verified = false
        and created_by = v_stallion.owner_id;
    end if;
  end if;

  v_subject_id := public.find_or_create_pedigree_horse(
    v_stallion.name,
    'stallion',
    v_birth_year,
    v_stallion.breed,
    v_stallion.color,
    v_stallion.country,
    v_stallion.owner_id,
    v_sire_id,
    v_dam_id
  );

  if v_subject_id is not null then
    update public.stallions
    set pedigree_horse_id = v_subject_id
    where id = p_stallion_id
      and pedigree_horse_id is null;
  end if;

  return v_subject_id;
end;
$function$;

grant execute on function public.backfill_listing_pedigree_horse(uuid)
  to authenticated;
grant execute on function public.backfill_stallion_pedigree_horse(uuid)
  to authenticated;

notify pgrst, 'reload schema';
