import { existsSync, readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

const ICON_PATHS = [
  "public/icon-192.png",
  "public/icon-512.png",
  "public/apple-touch-icon.png",
] as const;

describe("iPhone home-screen web app", () => {
  it("ships the PWA icons the manifest names", () => {
    const manifest = JSON.parse(readFileSync("public/manifest.json", "utf8")) as {
      background_color: string;
      display: string;
      icons: { src: string; sizes: string }[];
    };
    expect(manifest.display).toBe("standalone");
    expect(manifest.background_color).toBe("#08080C");
    const srcs = manifest.icons.map((icon) => icon.src);
    expect(srcs).toContain("/icon-192.png");
    expect(srcs).toContain("/icon-512.png");
    for (const path of ICON_PATHS) {
      expect(existsSync(path), path).toBe(true);
      expect(readFileSync(path)[0]).toBe(0x89);
    }
  });

  it("declares apple-touch-icon and iOS web-app chrome", () => {
    const layout = readFileSync("src/app/layout.tsx", "utf8");
    expect(layout).toContain("/apple-touch-icon.png");
    expect(layout).toContain("appleWebApp");
    expect(layout).toContain("black-translucent");
    expect(layout).toContain("themeColor: \"#08080C\"");
  });

  it("keeps iPhone Safari from zooming focused fields", () => {
    const css = readFileSync("src/app/globals.css", "utf8");
    expect(css).toContain("-webkit-text-size-adjust: 100%");
    expect(css).toContain("pointer: coarse");
    expect(css).toContain("font-size: 16px !important");

    const chat = readFileSync("src/components/chat/chat-page.tsx", "utf8");
    const composer = chat.match(
      /placeholder="Message ARIA[\s\S]{0,400}className=\{\s*cn\(([\s\S]*?)\)\s*\}/,
    );
    expect(composer?.[1]).toContain("text-base");
    expect(composer?.[1]).not.toContain("text-sm");
  });

  it("lets the iPhone web app use the microphone for ARIA voice", async () => {
    const { default: nextConfig } = await import("../../next.config");
    const rules = await nextConfig.headers!();
    const headers = Object.fromEntries(
      rules[0].headers.map((row) => [row.key, row.value]),
    );
    expect(headers["Permissions-Policy"]).toContain("microphone=(self)");
    expect(headers["Permissions-Policy"]).not.toContain("microphone=()");
  });

  it("allows 127.0.0.1 during next dev so a phone can load the app", async () => {
    const { default: nextConfig } = await import("../../next.config");
    expect(nextConfig.allowedDevOrigins).toEqual(
      expect.arrayContaining(["127.0.0.1", "localhost"]),
    );
  });
});



