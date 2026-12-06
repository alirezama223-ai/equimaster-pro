-- SHABDIZ: free basic horse listings (30 days, one active free listing per seller)
alter table public.horse_listing_orders
  drop constraint if exists horse_listing_orders_status_check;

alter table public.horse_listing_orders
  add constraint horse_listing_orders_status_check
  check (status in ('pending_payment','paid','free','failed','refunded','cancelled','expired'));

insert into public.horse_listing_pricing_plans
  (slug, name, visibility_level, duration_days, price, currency, sort_order, active, features)
values
  ('free_basic', 'Basic Free', 'Standard Visibility', 30, 0, 'EUR', 0, true,
   '["Horse information","Photos and video","Price and pedigree","Seller information","Standard search listing","Contact and messaging","Publication after moderation"]'::jsonb)
on conflict (slug) do update set
  name = excluded.name,
  visibility_level = excluded.visibility_level,
  duration_days = excluded.duration_days,
  price = excluded.price,
  currency = excluded.currency,
  sort_order = excluded.sort_order,
  active = excluded.active,
  features = excluded.features,
  updated_at = now();

create table if not exists public.horse_listing_free_claims (
  buyer_user_id uuid primary key references auth.users(id) on delete cascade,
  listing_id uuid not null references public.horse_listings(id) on delete cascade,
  expires_at timestamptz not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.horse_listing_free_claims enable row level security;
revoke all on public.horse_listing_free_claims from anon, authenticated, public;

create or replace function public.create_free_horse_listing_order(
  p_listing_id uuid,
  p_agb_version text,
  p_rules_version text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := auth.uid();
  v_listing public.horse_listings;
  v_plan public.horse_listing_pricing_plans;
  v_order_id uuid;
  v_expires_at timestamptz;
begin
  if v_user_id is null then
    raise exception 'not authenticated';
  end if;

  if p_agb_version is distinct from 'AGB-RC1-2026-09'
     or p_rules_version is distinct from 'MARKETPLACE-RULES-RC1-2026-09' then
    raise exception 'terms version mismatch';
  end if;

  select * into v_listing
  from public.horse_listings
  where id = p_listing_id and user_id = v_user_id
  for update;

  if not found then
    raise exception 'listing not found';
  end if;

  if v_listing.status = 'active' then
    raise exception 'listing already active';
  end if;

  select * into v_plan
  from public.horse_listing_pricing_plans
  where slug = 'free_basic' and active = true and price = 0
  limit 1;

  if not found then
    raise exception 'free plan unavailable';
  end if;

  -- Serialize free-plan claims per seller and reject another unexpired free listing.
  perform pg_advisory_xact_lock(hashtextextended(v_user_id::text, 0));

  if exists (
    select 1 from public.horse_listing_free_claims
    where buyer_user_id = v_user_id and expires_at > now()
  ) then
    raise exception 'free listing already used';
  end if;

  v_expires_at := now() + make_interval(days => v_plan.duration_days);

  insert into public.horse_listing_orders (
    listing_id, buyer_user_id, pricing_plan_id, plan_slug, plan_name,
    visibility_level, duration_days, amount, currency, status,
    paid_at, expires_at, agb_version, marketplace_rules_version,
    agb_accepted_at, metadata
  ) values (
    p_listing_id, v_user_id, v_plan.id, v_plan.slug, v_plan.name,
    v_plan.visibility_level, v_plan.duration_days, 0, v_plan.currency, 'free',
    now(), v_expires_at, p_agb_version, p_rules_version,
    now(), jsonb_build_object('source', 'free_basic_listing')
  ) returning id into v_order_id;

  insert into public.horse_listing_free_claims (buyer_user_id, listing_id, expires_at)
  values (v_user_id, p_listing_id, v_expires_at)
  on conflict (buyer_user_id) do update
    set listing_id = excluded.listing_id,
        expires_at = excluded.expires_at,
        updated_at = now();

  update public.horse_listings
  set listing_package_slug = v_plan.slug,
      listing_visibility = v_plan.visibility_level,
      listing_expires_at = v_expires_at,
      status = 'pending',
      published_at = null
  where id = p_listing_id;

  return v_order_id;
end;
$function$;

revoke all on function public.create_free_horse_listing_order(uuid, text, text) from public, anon;
grant execute on function public.create_free_horse_listing_order(uuid, text, text) to authenticated;

create or replace function public.moderate_horse_listing(
  p_listing_id uuid,
  p_to_status text,
  p_reason text default null
)
returns public.horse_listings
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_listing public.horse_listings;
  v_from_status text;
begin
  if not public.is_moderator() then
    raise exception 'not authorized';
  end if;

  if p_to_status not in ('active','rejected','paused','closed','pending') then
    raise exception 'invalid moderation status';
  end if;

  select * into v_listing
  from public.horse_listings
  where id = p_listing_id
  for update;

  if not found then
    raise exception 'listing not found';
  end if;

  if p_to_status = 'active' and not exists (
    select 1
    from public.horse_listing_orders o
    where o.listing_id = p_listing_id
      and o.buyer_user_id = v_listing.user_id
      and o.status in ('paid','free')
      and o.expires_at is not null
      and o.expires_at > now()
  ) then
    raise exception 'listing payment or valid free plan required';
  end if;

  v_from_status := v_listing.status;

  update public.horse_listings
  set status = p_to_status,
      published_at = case when p_to_status = 'active' then coalesce(published_at, now()) else null end
  where id = p_listing_id
  returning * into v_listing;

  insert into public.security_audit_events (
    event_type, severity, actor_user_id, target_user_id, metadata
  )
  values (
    'horse_listing_moderated',
    'info',
    auth.uid(),
    v_listing.user_id,
    jsonb_build_object(
      'listing_id', p_listing_id,
      'from_status', v_from_status,
      'to_status', p_to_status,
      'reason', nullif(trim(p_reason), '')
    )
  );

  return v_listing;
end;
$function$;

revoke all on function public.moderate_horse_listing(uuid, text, text) from public, anon;
grant execute on function public.moderate_horse_listing(uuid, text, text) to authenticated;

notify pgrst, 'reload schema';
