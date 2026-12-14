import type { Metadata } from "next";
import { readFileSync } from "node:fs";
import path from "node:path";
import styles from "./privacy.module.css";

export const metadata: Metadata = {
  title: "Privacy policy — Forge",
  description: "How Forge handles health data, accounts, and deletion.",
};

export default function PrivacyPolicyPage() {
  const html = readFileSync(path.join(process.cwd(), "public/privacy.html"), "utf8");
  const body = html.replace(/^[\s\S]*<main>/, "").replace(/<\/main>[\s\S]*$/, "");
  return (
    <main className={`mx-auto min-h-[100dvh] max-w-2xl px-5 py-16 ${styles.page}`}>
      <article
        className={`${styles.article} space-y-4 leading-relaxed [&_h1]:mb-1 [&_h1]:text-4xl [&_h1]:font-semibold [&_h2]:pt-6 [&_h2]:text-xl [&_h2]:font-semibold [&_.updated]:text-sm`}
        dangerouslySetInnerHTML={{ __html: body }}
      />
    </main>
  );
}
