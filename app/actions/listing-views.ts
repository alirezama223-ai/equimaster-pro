"use server";

import { headers } from "next/headers";
import {
  createListingViewFingerprint,
  normalizeUserAgent,
} from "@/app/lib/listing-views/fingerprint";
import { getClientIp } from "@/app/lib/security/request-context";
import { createClient } from "@/app/lib/supabase/server";
import { createServiceClient } from "@/app/lib/supabase/service";

export async function recordListingView(listingId: string): Promise<{ recorded: boolean; error?: string }> {
  if (!listingId) {
    return { recorded: false, error: "Invalid listing." };
  }

  try {
    // Resolve identity from the authenticated server session, never from action input.
    const supabase = await createClient();
    const {
      data: { user },
    } = await supabase.auth.getUser();

    // Vercel overwrites x-forwarded-for with the connecting client's public IP.
    // The fingerprint is keyed server-side and never accepted from the browser.
    const headerStore = await headers();
    const ip = await getClientIp();
    const userAgent = normalizeUserAgent(headerStore.get("user-agent"));
    const fingerprint = user
      ? null
      : createListingViewFingerprint(`${ip}\n${userAgent}`);

    const service = createServiceClient();
    const { data, error } = await service.rpc("record_listing_view_server", {
      p_listing_id: listingId,
      p_viewer_id: user?.id ?? null,
      p_fingerprint: fingerprint,
    });

    if (error) {
      console.error("[recordListingView] failed", {
        listingId,
        message: error.message,
        code: error.code,
      });
      return { recorded: false, error: "Unable to record listing view." };
    }

    return { recorded: Boolean(data) };
  } catch (error) {
    console.error("[recordListingView] server configuration error", {
      listingId,
      message: error instanceof Error ? error.message : "Unknown error",
    });
    return { recorded: false, error: "Unable to record listing view." };
  }
}
