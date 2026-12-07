#!/usr/bin/env python3
"""Fail if the App Store review blockers regress.

The iPhone build must ship a public privacy policy, a 17+ age gate that
matches the sexual-health and cycle content, no iCloud store for health
data, a delete path that actually erases the on-device account, and an
App Store Connect export plist.
"""

from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

REQUIRED_SENTENCES = (
    "Forge is for people 17 and older.",
    "ARIA is a lifestyle coach, not a doctor.",
    "Health data stays on this iPhone.",
    "Forge does not store health information in iCloud.",
    "Forge does not sell health data.",
    "Delete account and data on this iPhone removes the profile, chat, cycle logs, medicines, and people saved in Forge",
    "support@forge.health",
    "A departure copy is encrypted. Forge holds only that ciphertext for up to 30 days and deletes it when you download it.",
)


def fail(problems: list[str]) -> None:
    for problem in problems:
        print(problem, file=sys.stderr)
    sys.exit(1)


def main() -> None:
    problems: list[str] = []

    policy = (ROOT / "ForgeSwift/ForgeCore/Sources/ForgeCore/Intelligence/ForgePrivacyPolicy.swift").read_text()
    html = (ROOT / "public/privacy.html").read_text()
    age = (ROOT / "ForgeSwift/ForgeCore/Sources/ForgeCore/Intelligence/ForgeAgePolicy.swift").read_text()
    entitlements = (ROOT / "ForgeSwift/ForgeSwift/ForgeSwift.entitlements").read_text()
    info = (ROOT / "ForgeSwift/ForgeSwift/Info-Add.plist").read_text()
    export = (ROOT / "ForgeSwift/ExportOptions.plist").read_text()
    sharing = (ROOT / "ForgeSwift/ForgeSwift/Services/PartnerCycleSharing.swift").read_text()
    acceptance = (ROOT / "ForgeSwift/ForgeSwift/Services/CloudKitShareAcceptance.swift").read_text()
    delete = (ROOT / "ForgeSwift/ForgeSwift/AppStore+Profile.swift").read_text()
    blocked = (ROOT / "ForgeSwift/ForgeSwift/OnboardingView.swift").read_text()
    page = (ROOT / "src/app/privacy/page.tsx").read_text()

    for sentence in REQUIRED_SENTENCES:
        if sentence not in policy:
            problems.append(f"ForgePrivacyPolicy.swift missing: {sentence}")
        if sentence not in html:
            problems.append(f"public/privacy.html missing: {sentence}")

    if "https://cdn.jsdelivr.net/gh/akshithkonda1/Forge@main/public/privacy.html" not in policy:
        problems.append("privacy policy URL is not the public HTTPS page")
    if "public/privacy.html" not in page:
        problems.append("src/app/privacy/page.tsx does not render public/privacy.html")

    if "static let minimumYears = 17" not in age:
        problems.append("ForgeAgePolicy.minimumYears must be 17")
    if "ForgeAgePolicy.blockedMessage" not in blocked:
        problems.append("age block must use ForgeAgePolicy.blockedMessage")
    if "at least 13" in blocked:
        problems.append("age block still says 13")

    if "aps-environment" in entitlements:
        problems.append("ForgeSwift.entitlements still requests remote push")
    if "iCloud.com.forge.ForgeSwift" not in entitlements:
        problems.append("iCloud container is required so an upgrade can delete an old cycle card")
    if "CKSharingSupported" in info:
        problems.append("Info-Add.plist still turns on CloudKit sharing")
    if "import CloudKit" not in sharing or "modifyRecordZones" not in sharing:
        problems.append("PartnerCycleSharing must delete the old cycle zone")
    if "CKRecord(" in sharing or '["payload"]' in sharing or "modifyRecords(" in sharing:
        problems.append("PartnerCycleSharing must not save a cycle record")
    if "import CloudKit" in acceptance:
        problems.append("CloudKitShareAcceptance still imports CloudKit")

    if "<string>app-store-connect</string>" not in export:
        problems.append("ExportOptions.plist must use method app-store-connect")
    if not (ROOT / "scripts/archive-app-store.sh").is_file():
        problems.append("scripts/archive-app-store.sh is missing")

    if "clearChatHistory()" not in delete or "persistChat: false" not in delete:
        problems.append("deleteLocalAccount must clear chat and must not write it back")
    if "eraseForAccountDeletion()" not in delete:
        problems.append("deleteLocalAccount must erase cycle data")

    if problems:
        fail(problems)
    print("app store review checks ok")


if __name__ == "__main__":
    main()
