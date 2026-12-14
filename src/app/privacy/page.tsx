import type { Metadata } from "next";
import { readFileSync } from "node:fs";
import path from "node:path";

export const metadata: Metadata = {
  title: "Privacy policy — Forge",
  description: "How Forge handles health data, accounts, and deletion.",
};

export default function PrivacyPolicyPage() {
  const html = readFileSync(path.join(process.cwd(), "public/privacy.html"), "utf8");
  const body = html.replace(/^[\s\S]*<main>/, "").replace(/<\/main>[\s\S]*$/, "");
  return (
    <main
      className="mx-auto min-h-[100dvh] max-w-2xl bg-[#0c0c10] px-5 py-16 text-[#f4f1ea]"
      style={{ fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", system-ui, sans-serif' }}
    >
      <article
        className="space-y-4 text-[17px] leading-relaxed [&_a]:text-[#ffb087] [&_h1]:mb-1 [&_h1]:text-4xl [&_h1]:font-semibold [&_h2]:pt-6 [&_h2]:text-xl [&_h2]:font-semibold [&_.updated]:text-sm [&_.updated]:text-[#a39e94]"
        dangerouslySetInnerHTML={{ __html: body }}
      />
    </main>
  );
}
