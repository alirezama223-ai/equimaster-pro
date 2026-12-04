import { describe, expect, it } from "vitest";
import { hashClientIp, normalizeUserAgent } from "@/app/lib/listing-views/fingerprint";

describe("listing view fingerprint", () => {
  it("creates a stable one-way fingerprint for the same input", () => {
    expect(hashClientIp("203.0.113.10\nBrowser/1.0")).toBe(
      hashClientIp("203.0.113.10\nBrowser/1.0")
    );
  });

  it("changes when the IP or normalized user agent changes", () => {
    const first = hashClientIp("203.0.113.10\nBrowser/1.0");
    expect(hashClientIp("203.0.113.11\nBrowser/1.0")).not.toBe(first);
    expect(hashClientIp("203.0.113.10\nBrowser/2.0")).not.toBe(first);
  });

  it("normalizes missing and oversized user agents", () => {
    expect(normalizeUserAgent(null)).toBe("unknown");
    expect(normalizeUserAgent("  Browser/1.0  ")).toBe("Browser/1.0");
    expect(normalizeUserAgent("x".repeat(600))).toHaveLength(512);
  });
});
