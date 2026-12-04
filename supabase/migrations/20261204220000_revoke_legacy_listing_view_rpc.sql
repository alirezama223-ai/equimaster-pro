-- Finalize listing-view hardening only after the application has switched to
-- record_listing_view_server and anonymous/authenticated smoke tests pass.
-- This migration is intentionally separate from the additive RPC migration.
revoke execute on function public.record_listing_view(uuid, uuid, text, text)
  from public, anon, authenticated;

notify pgrst, 'reload schema';
