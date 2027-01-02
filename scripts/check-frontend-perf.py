#!/usr/bin/env python3
"""Lock the frontend performance fixes that a later edit could quietly undo.

These are source facts, not Instruments traces:

  * Chat used to rebuild the whole turn list inside every bubble row.
  * Long pages used to mount every card below the fold on first paint.
  * Release used to compile SwiftUI preview glue that never ships.

A regression here still builds. Repo Hygiene fails it on Linux in about a
second, before the macOS job spends ten minutes proving the same thing.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

CHAT_VIEWS = ROOT / "ForgeSwift/ForgeSwift/ChatMessageViews.swift"
CHAT_MODELS = ROOT / "ForgeSwift/ForgeSwift/ChatModels.swift"
PBXPROJ = ROOT / "ForgeSwift/ForgeSwift.xcodeproj/project.pbxproj"

LAZY_PAGES = {
    ROOT / "ForgeSwift/ForgeSwift/HomeView.swift": "ForgeScreenStack(lazy: true)",
    ROOT / "ForgeSwift/ForgeSwift/ProgressPageView.swift": "ForgeScreenStack(lazy: true)",
    ROOT / "ForgeSwift/ForgeSwift/Views/Menstrual/MenstrualHealthView.swift": "ForgeScreenStack(lazy: true)",
    ROOT / "ForgeSwift/ForgeSwift/SettingsPageView.swift": "LazyVStack(alignment: .leading, spacing: 0)",
    ROOT / "ForgeSwift/ForgeSwift/SleepNightTab.swift": "LazyVStack(alignment: .leading, spacing: ForgeLayout.sectionGap)",
    ROOT / "ForgeSwift/ForgeSwift/SleepSoundsTab.swift": "LazyVStack(alignment: .leading, spacing: ForgeLayout.sectionGap)",
    ROOT / "ForgeSwift/ForgeSwift/SleepAlarmTab.swift": "LazyVStack(alignment: .leading, spacing: ForgeLayout.sectionGap)",
}

PARTNER_PANE = ROOT / "ForgeSwift/ForgeSwift/Views/Menstrual/MenstrualHealthView+Partner.swift"


def read(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def main() -> int:
    findings: list[str] = []

    chat_views = read(CHAT_VIEWS)
    if "ChatTranscriptChrome.runPositions(in:" not in chat_views:
        findings.append(f"{CHAT_VIEWS.relative_to(ROOT)}: transcript rows must use runPositions(in:), not a per-row rebuild")
    if re.search(r"messages\.map\s*\{[^}]*ChatTranscriptChrome\.Turn", chat_views) and "func runPosition(at index: Int, in messages:" in chat_views:
        findings.append(f"{CHAT_VIEWS.relative_to(ROOT)}: per-row turn mapping is back")
    if "AnyView(transcriptTopCards)" in chat_views or "var topContent: AnyView" in chat_views:
        findings.append(f"{CHAT_VIEWS.relative_to(ROOT)}: transcript top content should stay generic, not AnyView")
    if re.search(r"ScrollView\(showsIndicators: false\) \{\s*VStack\(spacing: 0\)", chat_views):
        findings.append(f"{CHAT_VIEWS.relative_to(ROOT)}: chat scroll must not wrap the transcript in an eager VStack")
    if "LazyVStack(spacing: 0)" not in chat_views:
        findings.append(f"{CHAT_VIEWS.relative_to(ROOT)}: chat transcript must use LazyVStack as the scroll content")
    if "ForEach(rows)" not in chat_views:
        findings.append(f"{CHAT_VIEWS.relative_to(ROOT)}: transcript rows must be direct LazyVStack children")
    if "scrollTo(edge: .bottom)" not in chat_views or "defaultScrollAnchor(.bottom)" not in chat_views:
        findings.append(f"{CHAT_VIEWS.relative_to(ROOT)}: lazy chat must scroll to the bottom edge, not an unrealized id")

    chat_models = read(CHAT_MODELS)
    if "static func runPositions(" not in chat_models:
        findings.append(f"{CHAT_MODELS.relative_to(ROOT)}: missing ChatTranscriptChrome.runPositions")

    for path, needle in LAZY_PAGES.items():
        text = read(path)
        if needle not in text:
            findings.append(f"{path.relative_to(ROOT)}: expected lazy container `{needle}`")

    partner = read(PARTNER_PANE)
    if re.search(r"var partnerContent: some View \{\s*VStack", partner):
        findings.append(f"{PARTNER_PANE.relative_to(ROOT)}: partner pane must stay flattened for the lazy page stack")
    if re.search(r"var partnerOnlySupporterContent: some View \{\s*VStack", partner):
        findings.append(f"{PARTNER_PANE.relative_to(ROOT)}: supporter pane must stay flattened for the lazy page stack")

    # Lifestyle segment stacks stay lazy so below-the-fold cards do not mount on first paint.
    for path, needle in (
        (ROOT / "ForgeSwift/ForgeSwift/LifestyleView.swift", "LazyVStack(alignment: .leading, spacing: ForgeLayout.sectionGap)"),
        (ROOT / "ForgeSwift/ForgeSwift/LifestyleWellbeingView.swift", "LazyVStack(alignment: .leading, spacing: ForgeLayout.sectionGap)"),
        (ROOT / "ForgeSwift/ForgeSwift/LifestyleNutritionView.swift", "LazyVStack(spacing: ForgeLayout.sectionGap)"),
    ):
        if needle not in read(path):
            findings.append(f"{path.relative_to(ROOT)}: expected lazy container `{needle}`")

    # Progress mosaic and HobbyPathCard must not decode UserDefaults or build DateFormatters in body.
    progress_stats = read(ROOT / "ForgeSwift/ForgeSwift/ProgressStatsView.swift")
    if re.search(r"private var mosaic: StatsMosaic\.Snapshot \{\s*let manual = StatsManualLog\.load\(\)", progress_stats):
        findings.append("ForgeSwift/ForgeSwift/ProgressStatsView.swift: StatsMosaicCard.mosaic must not decode UserDefaults on every render")
    if "private func makeSnapshot(" not in progress_stats:
        findings.append("ForgeSwift/ForgeSwift/ProgressStatsView.swift: QuickStatsOverviewView must compute overview buckets in a single pass")

    wellbeing = read(ROOT / "ForgeSwift/ForgeSwift/LifestyleWellbeingView.swift")
    if re.search(r"private static func todayISO\(\) -> String \{\s*let f = DateFormatter\(\)", wellbeing):
        findings.append("ForgeSwift/ForgeSwift/LifestyleWellbeingView.swift: HobbyPathCard.todayISO must reuse a static DateFormatter")

    hydration = read(ROOT / "ForgeSwift/ForgeSwift/Views/Hydration/HydrationView.swift")
    if "guard scenePhase == .active else { return }" not in hydration:
        findings.append("ForgeSwift/ForgeSwift/Views/Hydration/HydrationView.swift: HydrationView timer must pause when backgrounded")

    # Truncating Int(Double) traps on NaN or infinity. These view files use
    # forgeTruncatedInt instead. Int(ceil(...)) and Int(x.rounded(...)) forms
    # are left as they were, matching the stability sweep.
    truncating_int_views = (
        "LifestyleHealthCards.swift",
        "YourDayView.swift",
        "Views/Menstrual/MenstrualHealthView.swift",
        "Views/Menstrual/MenstrualHealthView+Clinical.swift",
        "Views/Menstrual/MenstrualHealthView+Partner.swift",
        "LifestyleNutritionView.swift",
        "SleepInsightCards.swift",
        "DataPermissionsView.swift",
        "HomeView.swift",
        "LifestyleWellbeingView.swift",
    )
    for name in truncating_int_views:
        path = ROOT / "ForgeSwift/ForgeSwift" / name
        for number, line in enumerate(read(path).splitlines(), start=1):
            stripped = line.strip()
            if stripped.startswith("//"):
                continue
            for match in re.finditer(r"\bInt\(", line):
                rest = line[match.end():]
                if rest.startswith("ceil(") or ".rounded(" in rest.split(")")[0] or rest.startswith("(") and ".rounded(" in rest:
                    continue
                findings.append(
                    f"{path.relative_to(ROOT)}:{number}: truncating Int(...) can trap; use forgeTruncatedInt"
                )

    pbx = read(PBXPROJ)
    # Debug keeps previews. Release configurations for the phone and watch
    # targets must not compile preview glue into the shipping binary.
    release_preview_on = 0
    blocks = re.split(r"isa = XCBuildConfiguration;", pbx)
    for block in blocks:
        if "ENABLE_PREVIEWS = YES;" in block and "name = Release;" in block:
            release_preview_on += 1
    if release_preview_on:
        findings.append(
            f"{PBXPROJ.relative_to(ROOT)}: {release_preview_on} Release configuration(s) still set ENABLE_PREVIEWS = YES"
        )

    if findings:
        print("Frontend performance regressions:\n")
        for item in findings:
            print(f"  {item}")
        print(f"\n{len(findings)} problem(s).")
        return 1

    print("check-frontend-perf: chat batching, lazy pages, and Release previews OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
