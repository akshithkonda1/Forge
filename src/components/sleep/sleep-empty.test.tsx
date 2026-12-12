import { cleanup, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";

import { useAppStore } from "@/stores/useAppStore";

import { SleepBreakdown } from "./sleep-breakdown";
import { SleepPage } from "./sleep-page";
import { SleepScoreRing } from "./sleep-score-ring";
import { SleepScoreTrends } from "./sleep-score-trends";
import { SleepTimeline } from "./sleep-timeline";

vi.mock("next/dynamic", async () => {
  const { SleepScoreTrends } = await import("./sleep-score-trends");
  return { default: () => SleepScoreTrends };
});

vi.mock("@/components/brand/premium-atmosphere", () => ({
  PremiumAtmosphere: () => null,
  PremiumEntrance: ({ children }: { children: React.ReactNode }) => <div>{children}</div>,
}));

const originalSleep = useAppStore.getState().sleepData;

describe("sleep empty night", () => {
  afterEach(() => {
    cleanup();
    useAppStore.setState({ sleepData: originalSleep });
  });

  it("guards ring, timeline, and breakdown so empty sleepData cannot crash", () => {
    useAppStore.setState({ sleepData: [] });

    expect(() => render(<SleepScoreRing />)).not.toThrow();
    expect(() => render(<SleepTimeline />)).not.toThrow();
    expect(() => render(<SleepBreakdown />)).not.toThrow();
    expect(screen.getAllByText("No sleep yet").length).toBe(3);
  });

  it("renders one page empty state and does not show SleepScoreTrends charts", () => {
    useAppStore.setState({ sleepData: [] });

    expect(() => render(<SleepScoreTrends />)).not.toThrow();
    cleanup();

    expect(() => render(<SleepPage />)).not.toThrow();
    expect(screen.getAllByText("No sleep yet").length).toBe(1);
    expect(screen.queryByText("Sleep Stages")).toBeNull();
    expect(screen.queryByText("Breakdown")).toBeNull();
    expect(screen.queryByText("Sleep trend")).toBeNull();
  });
});
