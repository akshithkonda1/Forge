import { cleanup, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";

vi.mock("@/components/brand/aria-mark", () => ({
  AriaMark: () => <span data-testid="aria-mark" />,
}));

import { BottomNav } from "./bottom-nav";

describe("BottomNav", () => {
  afterEach(() => {
    cleanup();
  });

  it("centers ARIA and names the train tab the way the iPhone does", () => {
    render(<BottomNav activeTab="home" onTabChange={() => {}} />);
    const labels = screen.getAllByRole("button").map((button) => button.getAttribute("aria-label"));
    expect(labels).toEqual(["Home", "Train", "ARIA", "Sleep", "You"]);
  });
});
