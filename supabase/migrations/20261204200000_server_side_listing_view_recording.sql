-- Server-only, atomic listing view recording.
-- Anonymous/authenticated clients must not call this RPC directly.
-- The Next.js server action invokes it using the server-only service-role key.

create table if not exists public.listing_view_dedup (
  listing_id uuid not null references public.horse_listings(id) on delete cascade,
  viewer_key text not null,
  last_viewed_at timestamptz not null default now(),
  primary key (listing_id, viewer_key)
);

alter table public.listing_view_dedup enable row level security;
revoke all on public.listing_view_dedup from anon, authenticated, public;
grant select, insert, update, delete on public.listing_view_dedup to service_role;

create or replace function public.record_listing_view_server(
  p_listing_id uuid,
  p_viewer_id uuid,
  p_fingerprint text
)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
declare
  v_seller_id uuid;
  v_listing_name text;
  v_view_count integer;
  v_milestone integer;
  v_viewer_key text;
  v_claim_role text;
begin
  v_claim_role := current_setting('request.jwt.claim.role', true);
  if v_claim_role is distinct from 'service_role' then
    raise exception 'service role required';
  end if;

  if p_listing_id is null then
    return false;
  end if;

  if p_viewer_id is null then
    if p_fingerprint is null or length(trim(p_fingerprint)) < 32 then
      return false;
    end if;
    v_viewer_key := 'guest:' || left(p_fingerprint, 128);
  else
    v_viewer_key := 'user:' || p_viewer_id::text;
  end if;

  select hl.user_id, hl.name
    into v_seller_id, v_listing_name
  from public.horse_listings hl
  where hl.id = p_listing_id
    and hl.status = 'active';

  if not found then
    return false;
  end if;

  if p_viewer_id is not null and p_viewer_id = v_seller_id then
    return false;
  end if;

  insert into public.listing_view_dedup(listing_id, viewer_key, last_viewed_at)
  values (p_listing_id, v_viewer_key, now())
  on conflict (listing_id, viewer_key)
  do update set last_viewed_at = excluded.last_viewed_at
    where public.listing_view_dedup.last_viewed_at <= now() - interval '24 hours';

  if not found then
    return false;
  end if;

  insert into public.listing_views(listing_id, viewer_id, ip_hash, user_agent)
  values (
    p_listing_id,
    p_viewer_id,
    case when p_viewer_id is null then left(p_fingerprint, 128) else null end,
    case when p_viewer_id is null then 'server-recorded' else null end
  );

  update public.horse_listings
  set view_count = coalesce(view_count, 0) + 1
  where id = p_listing_id
  returning view_count into v_view_count;

  foreach v_milestone in array array[10, 50, 100, 500, 1000] loop
    if v_view_count = v_milestone then
      perform public.create_user_notification(
        v_seller_id,
        'listing_view_milestone',
        format('Listing reached %s views', v_milestone),
        format('%s has reached %s views.', coalesce(v_listing_name, 'Your listing'), v_milestone),
        p_listing_id
      );
    end if;
  end loop;

  return true;
end;
$function$;

revoke all on function public.record_listing_view_server(uuid, uuid, text) from public, anon, authenticated;
grant execute on function public.record_listing_view_server(uuid, uuid, text) to service_role;

-- Prevent direct caller-supplied fingerprints from bypassing the server-side gate.
revoke execute on function public.record_listing_view(uuid, uuid, text, text) from public, anon, authenticated;
