import Link from "next/link";

export function SampleDataNote() {
  return (
    <p
      role="note"
      className="shrink-0 border-b border-white/[0.06] bg-surface px-4 py-2 text-center text-xs leading-5 text-text-secondary"
    >
      Sample data. The iPhone app is Forge.{" "}
      <Link href="/privacy" className="text-ember underline underline-offset-2">
        Privacy
      </Link>
    </p>
  );
}
