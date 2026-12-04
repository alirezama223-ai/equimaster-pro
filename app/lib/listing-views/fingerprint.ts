import { createHmac } from "crypto";

export function createListingViewFingerprint(
  value: string,
  secret = process.env.LISTING_VIEW_FINGERPRINT_SECRET
): string {
  if (!secret || Buffer.byteLength(secret, "utf8") < 32) {
    throw new Error("LISTING_VIEW_FINGERPRINT_SECRET must contain at least 32 bytes.");
  }

  return createHmac("sha256", secret).update(value.trim()).digest("hex");
}

export function normalizeUserAgent(userAgent: string | null): string {
  return (userAgent ?? "unknown").trim().slice(0, 512) || "unknown";
}
