import { describe, expect, it } from "vitest";
import {
  createListingViewFingerprint,
  normalizeUserAgent,
} from "@/app/lib/listing-views/fingerprint";

const secret = "test-only-secret-with-at-least-32-bytes";

describe("listing view fingerprint", () => {
  it("creates a stable keyed fingerprint for the same input", () => {
    expect(createListingViewFingerprint("203.0.113.10\nBrowser/1.0", secret)).toBe(
      createListingViewFingerprint("203.0.113.10\nBrowser/1.0", secret)
    );
  });

  it("changes when the IP, normalized user agent, or secret changes", () => {
    const first = createListingViewFingerprint("203.0.113.10\nBrowser/1.0", secret);
    expect(createListingViewFingerprint("203.0.113.11\nBrowser/1.0", secret)).not.toBe(first);
    expect(createListingViewFingerprint("203.0.113.10\nBrowser/2.0", secret)).not.toBe(first);
    expect(createListingViewFingerprint("203.0.113.10\nBrowser/1.0", secret + "-rotated")).not.toBe(first);
  });

  it("rejects a missing or weak secret", () => {
    expect(() => createListingViewFingerprint("203.0.113.10", "")).toThrow(
      "LISTING_VIEW_FINGERPRINT_SECRET"
    );
    expect(() => createListingViewFingerprint("203.0.113.10", "too-short")).toThrow(
      "LISTING_VIEW_FINGERPRINT_SECRET"
    );
  });

  it("normalizes missing and oversized user agents", () => {
    expect(normalizeUserAgent(null)).toBe("unknown");
    expect(normalizeUserAgent("  Browser/1.0  ")).toBe("Browser/1.0");
    expect(normalizeUserAgent("x".repeat(600))).toHaveLength(512);
  });
});
