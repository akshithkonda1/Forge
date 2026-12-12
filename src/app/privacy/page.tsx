import type { Metadata } from "next";
import { readFileSync } from "node:fs";
import path from "node:path";

export const metadata: Metadata = {
  title: "Privacy policy — Forge",
  description: "Privacy policy for the Forge iPhone, Watch, and widget apps.",
};

type Block =
  | { kind: "h1" | "h2"; text: string }
  | { kind: "p"; text: string }
  | { kind: "ul"; items: string[] };

function inline(text: string) {
  const parts = text.split(/(\*\*[^*]+\*\*|`[^`]+`)/g);
  return parts.map((part, index) => {
    if (part.startsWith("**") && part.endsWith("**")) {
      return <strong key={index}>{part.slice(2, -2)}</strong>;
    }
    if (part.startsWith("`") && part.endsWith("`")) {
      return <code key={index}>{part.slice(1, -1)}</code>;
    }
    return <span key={index}>{part}</span>;
  });
}

function blocksFrom(markdown: string): Block[] {
  const blocks: Block[] = [];
  let list: string[] | null = null;
  const flush = () => {
    if (list) {
      blocks.push({ kind: "ul", items: list });
      list = null;
    }
  };
  for (const raw of markdown.split("\n")) {
    const line = raw.trim();
    if (!line) {
      flush();
      continue;
    }
    if (line.startsWith("# ")) {
      flush();
      blocks.push({ kind: "h1", text: line.slice(2) });
      continue;
    }
    if (line.startsWith("## ")) {
      flush();
      blocks.push({ kind: "h2", text: line.slice(3) });
      continue;
    }
    if (line.startsWith("- ")) {
      list = list ?? [];
      list.push(line.slice(2));
      continue;
    }
    flush();
    blocks.push({ kind: "p", text: line });
  }
  flush();
  return blocks;
}

export default function PrivacyPage() {
  const markdown = readFileSync(
    path.join(process.cwd(), "docs/privacy-policy.md"),
    "utf8"
  );
  const blocks = blocksFrom(markdown);
  return (
    <main className="mx-auto min-h-[100dvh] max-w-lg bg-background px-5 py-12 text-text-secondary">
      {blocks.map((block, index) => {
        if (block.kind === "h1") {
          return (
            <h1 key={index} className="mb-4 text-3xl font-semibold tracking-tight text-text-primary">
              {block.text}
            </h1>
          );
        }
        if (block.kind === "h2") {
          return (
            <h2 key={index} className="mb-2 mt-8 text-lg font-semibold text-text-primary">
              {block.text}
            </h2>
          );
        }
        if (block.kind === "ul") {
          return (
            <ul key={index} className="mb-4 list-disc space-y-2 pl-5">
              {block.items.map((item) => (
                <li key={item}>{inline(item)}</li>
              ))}
            </ul>
          );
        }
        return (
          <p key={index} className="mb-4">
            {inline(block.text)}
          </p>
        );
      })}
    </main>
  );
}
