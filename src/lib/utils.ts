import { type ClassValue, clsx } from "clsx";
import { twMerge } from "tailwind-merge";

// Non-iOS change: launch-stability path-filter skip demo (do not merge).

export function cn(...inputs: ClassValue[]) {
  return twMerge(clsx(inputs));
}

export function formatNumber(num: number): string {
  if (num >= 1000) {
    return `${(num / 1000).toFixed(1)}k`;
  }
  return num.toString();
}

export { readinessHex as getReadinessColor, readinessLabel as getReadinessLabel } from "@/lib/readiness-tokens";
