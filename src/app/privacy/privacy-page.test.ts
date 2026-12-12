import { readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../../..");

describe("public privacy policy", () => {
  const markdown = readFileSync(path.join(root, "docs/privacy-policy.md"), "utf8");
  const html = readFileSync(path.join(root, "docs/privacy.html"), "utf8");

  it("keeps the on-device promise in both the source and the public page", () => {
    const promise = "Health data always stays on device, never goes to a server.";
    expect(markdown).toContain(promise);
    expect(html).toContain(promise);
    expect(markdown).toContain("Effective 29 November 2026");
    expect(html).toContain("Effective 29 November 2026");
    expect(markdown).toContain("Bedroom photos and workout form photos stay on this iPhone.");
    expect(html).toContain("Bedroom photos and workout form photos stay on this iPhone.");
  });
});
