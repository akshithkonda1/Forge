#!/usr/bin/env python3
"""Lock privacy manifests, and keep the partner-cycle wake off by default.

The required-reason API declarations are not compiled. A missing SystemBootTime
reason is an App Store rejection (ITMS-91053) that a green build will not show,
and a manifest left out of Copy Bundle Resources never reaches App Store Connect.

Partner-cycle silent push is a separate decision. The background mode and the
CKDatabaseSubscription ship only when Info.plist sets FORGEPartnerCyclePushEnabled
to true. The committed plist does not. Absent is off. This gate does not decide
whether sharing survives; it refuses to ship the wake on while that is open.

System boot time is held to reason 35F9.1 (elapsed time inside the app, not sent
off device). Call sites are an allowlist.

Exit 1 on any finding.
"""

from __future__ import annotations

import os
import plistlib
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

ALLOWED_REASONS: dict[str, set[str]] = {
    "NSPrivacyAccessedAPICategoryUserDefaults": {"CA92.1", "1C8F.1", "C56D.1", "AC6B.1"},
    "NSPrivacyAccessedAPICategorySystemBootTime": {"35F9.1", "8FFB.1", "3D61.1"},
    "NSPrivacyAccessedAPICategoryFileTimestamp": {"DDA9.1", "C617.1", "3B52.1", "0A2A.1"},
    "NSPrivacyAccessedAPICategoryDiskSpace": {"85F4.1", "E174.1", "7D9E.1", "B728.1"},
    "NSPrivacyAccessedAPICategoryActiveKeyboards": {"3EC4.1", "54BD.1"},
}

USER_DEFAULTS = "NSPrivacyAccessedAPICategoryUserDefaults"
BOOT_TIME = "NSPrivacyAccessedAPICategorySystemBootTime"
ON_DEVICE_BOOT_REASON = "35F9.1"
PUSH_FLAG = "FORGEPartnerCyclePushEnabled"

BOOT_ALLOWLIST = {
    "ForgeSwift/ForgeSwift/AriaForgePrep.swift",
}

MANIFESTS = {
    "ForgeSwift": "ForgeSwift/ForgeSwift/PrivacyInfo.xcprivacy",
    "ForgeWatch": "ForgeSwift/ForgeWatch/PrivacyInfo.xcprivacy",
    "ForgeWidgetExtension": "ForgeSwift/ForgeWidgetExtension/PrivacyInfo.xcprivacy",
    "ForgeMessagesExtension": "ForgeSwift/ForgeMessagesExtension/PrivacyInfo.xcprivacy",
    "ForgeShareExtension": "ForgeSwift/ForgeShareExtension/PrivacyInfo.xcprivacy",
}

TARGET_SOURCES: dict[str, list[str]] = {
    "ForgeSwift": ["ForgeSwift/ForgeSwift"],
    "ForgeWatch": ["ForgeSwift/ForgeWatch"],
    "ForgeWatchWidgets": ["ForgeSwift/ForgeWatch/Complications"],
    "ForgeWidgetExtension": ["ForgeSwift/ForgeWidgetExtension"],
    "ForgeMessagesExtension": ["ForgeSwift/ForgeMessagesExtension"],
    "ForgeShareExtension": ["ForgeSwift/ForgeShareExtension"],
}

SKIP_DIRS = {".git", "build", "DerivedData", ".build", "node_modules", "Tests"}

PROJECT = "ForgeSwift/ForgeSwift.xcodeproj/project.pbxproj"
INFO_ADD = "ForgeSwift/Info-Add.plist"
APP_INFO_ADD = "ForgeSwift/ForgeSwift/Info-Add.plist"
SUBSCRIPTION = "ForgeSwift/ForgeSwift/Services/PartnerCycleSharing.swift"
HANDLER = "ForgeSwift/ForgeSwift/Services/CloudKitShareAcceptance.swift"
SLEEP_AUDIO = "ForgeSwift/ForgeSwift/SleepSoundEngine.swift"

KNOWN_BACKGROUND_MODES = {"audio", "remote-notification"}

APP_GROUP_RE = re.compile(r"UserDefaults\(\s*suiteName:|\bHomeWidgetSnapshotStore\b")
STANDARD_RE = re.compile(r"\bUserDefaults\.standard\b")
BOOT_RE = re.compile(r"\.systemUptime\b|\bmach_absolute_time\b")
LEAK_RE = re.compile(r"\bURLSession\b|\bURLRequest\b")
VISIBLE_PUSH_RE = re.compile(
    r"\b(alertBody|soundName|desiredKeys|shouldSendMutableContent)\b|shouldBadge\s*=\s*true"
)
GATE_TRUE_RE = re.compile(
    r"FORGEPartnerCyclePushEnabled[\s\S]{0,240}==\s*true"
)
# Any CloudKit subscription the app constructs. #612 removed the partner-cycle
# subscription, so the flag gate is only required while one exists.
SUBSCRIPTION_RE = re.compile(r"\bCK(?:Database|Query|RecordZone)Subscription\s*\(")

# Multi-line objects close with a newline and tabs. File references and build
# files are one line, so a newline-only pattern misses every PrivacyInfo.
_OBJECT_RE = re.compile(
    r"\n\t\t([A-Z0-9]{24})(?: /\* .*? \*/)? = \{\n(.*?)\n\t\t\};",
    re.S,
)
_INLINE_RE = re.compile(
    r"\n\t\t([A-Z0-9]{24})(?: /\* .*? \*/)? = \{([^}\n]*)\};"
)


def strip_swift_comments(text: str) -> str:
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    return re.sub(r"//[^\n]*", "", text)


def strip_xml_comments(text: str) -> str:
    return re.sub(r"<!--.*?-->", "", text, flags=re.S)


def load_plist(text: str) -> dict:
    loaded = plistlib.loads(strip_xml_comments(text).encode("utf-8"))
    if not isinstance(loaded, dict):
        raise ValueError("plist root is not a dictionary")
    return loaded


def reason_map(manifest: dict) -> dict[str, set[str]]:
    found: dict[str, set[str]] = {}
    for entry in manifest.get("NSPrivacyAccessedAPITypes") or []:
        if not isinstance(entry, dict):
            continue
        name = entry.get("NSPrivacyAccessedAPIType")
        if not isinstance(name, str):
            continue
        reasons = entry.get("NSPrivacyAccessedAPITypeReasons") or []
        found.setdefault(name, set()).update(reason for reason in reasons if isinstance(reason, str))
    return found


def boot_files_in(sources: dict[str, str]) -> list[str]:
    return sorted(
        path for path, text in sources.items() if BOOT_RE.search(strip_swift_comments(text))
    )


def manifest_findings(
    target: str,
    manifest: dict,
    *,
    uses_app_group: bool,
    uses_standard_defaults: bool,
    boot_files: list[str],
    boot_leaks: list[str],
) -> list[str]:
    findings: list[str] = []
    if manifest.get("NSPrivacyTracking") is not False:
        findings.append(f"[{target}] NSPrivacyTracking must be false")
    if manifest.get("NSPrivacyTrackingDomains") != []:
        findings.append(f"[{target}] NSPrivacyTrackingDomains must be empty")

    seen: list[str] = []
    for entry in manifest.get("NSPrivacyAccessedAPITypes") or []:
        if not isinstance(entry, dict):
            findings.append(f"[{target}] NSPrivacyAccessedAPITypes entry is not a dictionary")
            continue
        name = entry.get("NSPrivacyAccessedAPIType")
        reasons = entry.get("NSPrivacyAccessedAPITypeReasons") or []
        if not isinstance(name, str) or name not in ALLOWED_REASONS:
            findings.append(f"[{target}] unknown required-reason category {name!r}")
            continue
        if name in seen:
            findings.append(f"[{target}] {name} is declared twice")
        seen.append(name)
        if not reasons:
            findings.append(f"[{target}] {name} has no reason codes")
        for reason in reasons:
            if reason not in ALLOWED_REASONS[name]:
                findings.append(
                    f"[{target}] {name} reason {reason} is not a code Apple publishes"
                )

    reasons = reason_map(manifest)
    defaults = reasons.get(USER_DEFAULTS, set())
    if uses_app_group and "1C8F.1" not in defaults:
        findings.append(
            f"[{target}] reads or writes an App Group but does not declare "
            f"UserDefaults reason 1C8F.1. CA92.1 covers only this target's own defaults."
        )
    if uses_standard_defaults and "CA92.1" not in defaults:
        findings.append(
            f"[{target}] uses UserDefaults.standard but does not declare reason CA92.1"
        )

    boot = reasons.get(BOOT_TIME, set())
    if boot_files:
        if ON_DEVICE_BOOT_REASON not in boot:
            findings.append(
                f"[{target}] calls systemUptime or mach_absolute_time but does not "
                f"declare SystemBootTime reason {ON_DEVICE_BOOT_REASON}"
            )
        extra = boot - {ON_DEVICE_BOOT_REASON}
        if extra:
            listed = ", ".join(sorted(extra))
            findings.append(
                f"[{target}] system boot time here is on-device elapsed time only; "
                f"do not declare {listed} (those codes allow sending it off device)"
            )
        for path in boot_files:
            if path not in BOOT_ALLOWLIST:
                findings.append(
                    f"[{target}] {path} calls system boot time and is not in the "
                    f"on-device allowlist. {ON_DEVICE_BOOT_REASON} forbids sending "
                    f"the value, or anything derived from it, off device."
                )
    for path in boot_leaks:
        findings.append(
            f"[{target}] {path} calls system boot time and also URLSession/URLRequest. "
            f"{ON_DEVICE_BOOT_REASON} forbids sending that value off device."
        )
    return findings


def _function_body(source: str, name: str) -> str:
    code = strip_swift_comments(source)
    match = re.search(rf"\bfunc {re.escape(name)}\b", code)
    if match is None:
        return ""
    start = code.find("{", match.end())
    if start < 0:
        return ""
    depth = 0
    for index in range(start, len(code)):
        char = code[index]
        if char == "{":
            depth += 1
        elif char == "}":
            depth -= 1
            if depth == 0:
                return code[start : index + 1]
    return code[start:]


def _push_is_gated(subscription: str) -> bool:
    body = _function_body(subscription, "subscribeToUpdates")
    if "CKDatabaseSubscription" not in body:
        return True
    head = body.split("CKDatabaseSubscription", 1)[0]
    return "silentPushEnabled" in head or PUSH_FLAG in head


def _silent_subscription(subscription: str) -> bool:
    body = _function_body(subscription, "subscribeToUpdates")
    return "CKDatabaseSubscription" in body and bool(
        re.search(r"shouldSendContentAvailable\s*=\s*true", body)
    )


def _has_handler(handler: str) -> bool:
    return "didReceiveRemoteNotification" in strip_swift_comments(handler)


def gate_findings(subscription: str) -> list[str]:
    code = strip_swift_comments(subscription)
    if not SUBSCRIPTION_RE.search(code):
        # No subscription is registered, so there is no silent push to gate.
        return []
    if "silentPushEnabled" not in code or not GATE_TRUE_RE.search(code):
        return [
            "Partner-cycle silent push must read FORGEPartnerCyclePushEnabled "
            "and be true only when that Info.plist flag is true. Absent stays off."
        ]
    return []


def background_findings(
    modes: list[str],
    subscription: str,
    handler: str,
    *,
    sleep_audio_present: bool,
    push_enabled: bool,
) -> list[str]:
    findings: list[str] = []
    unknown = sorted({mode for mode in modes if mode not in KNOWN_BACKGROUND_MODES})
    if unknown:
        findings.append(
            "UIBackgroundModes contains "
            + ", ".join(unknown)
            + ", which this gate does not allow."
        )
    if sleep_audio_present and "audio" not in modes:
        findings.append(
            "SleepSoundEngine is still in the app, so UIBackgroundModes must keep audio."
        )

    body = _function_body(subscription, "subscribeToUpdates")
    if "CKDatabaseSubscription" in body and VISIBLE_PUSH_RE.search(body):
        findings.append(
            "subscribeToUpdates puts alertBody, sound, a badge, or desiredKeys on the "
            "CloudKit push. The partner-cycle wake is content-available only."
        )

    remote = "remote-notification" in modes
    if remote and not push_enabled:
        findings.append(
            "remote-notification is in UIBackgroundModes while "
            f"{PUSH_FLAG} is not true. Partner-cycle silent push stays off "
            "until that decision is made."
        )
    if push_enabled and not remote:
        findings.append(
            f"{PUSH_FLAG} is true but UIBackgroundModes has no remote-notification, "
            "so iOS will not deliver the silent push."
        )
    if not push_enabled and not _push_is_gated(subscription):
        findings.append(
            "subscribeToUpdates registers a CKDatabaseSubscription without checking "
            f"{PUSH_FLAG} first. The wake stays off until that flag is true."
        )
    if push_enabled and (not _silent_subscription(subscription) or not _has_handler(handler)):
        findings.append(
            f"{PUSH_FLAG} is true, so remote-notification, the content-available "
            "CKDatabaseSubscription, and didReceiveRemoteNotification must all be present."
        )
    return findings


def stray_subscription_findings(sources: dict[str, str]) -> list[str]:
    """A CloudKit subscription outside PartnerCycleSharing would dodge the gate."""
    findings: list[str] = []
    for path, text in sorted(sources.items()):
        if path == SUBSCRIPTION:
            continue
        if SUBSCRIPTION_RE.search(strip_swift_comments(text)):
            findings.append(
                f"{path} creates a CloudKit subscription. Register subscriptions only in "
                f"{SUBSCRIPTION}, behind {PUSH_FLAG}."
            )
    return findings


def registration_findings(acceptance: str, *, push_enabled: bool) -> list[str]:
    code = strip_swift_comments(acceptance)
    index = code.find("registerForRemoteNotifications")
    if index < 0:
        if push_enabled:
            return [
                f"{PUSH_FLAG} is true but nothing calls registerForRemoteNotifications."
            ]
        return []
    window = code[max(0, index - 500) : index]
    if not push_enabled and "silentPushEnabled" not in window:
        return [
            "registerForRemoteNotifications runs even though partner-cycle push is off. "
            f"Gate it on {PUSH_FLAG}."
        ]
    return []


def _owned_roots(target: str) -> tuple[list[str], list[str]]:
    mine = TARGET_SOURCES[target]
    others = [
        root
        for name, roots in TARGET_SOURCES.items()
        if name != target
        for root in roots
        if any(root.startswith(mine_root + "/") for mine_root in mine)
    ]
    return mine, others


def _swift_sources(root: Path, target: str) -> list[Path]:
    mine, excluded = _owned_roots(target)
    excluded_paths = [root / rel for rel in excluded]
    found: list[Path] = []
    for rel in mine:
        base = root / rel
        if not base.is_dir():
            continue
        for dirpath, dirnames, filenames in os.walk(base):
            dirnames[:] = [directory for directory in dirnames if directory not in SKIP_DIRS]
            current = Path(dirpath)
            if any(current == exc or exc in current.parents for exc in excluded_paths):
                dirnames[:] = []
                continue
            found.extend(current / name for name in filenames if name.endswith(".swift"))
    return sorted(found)


def _read(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def _app_swift_sources(root: Path) -> dict[str, str]:
    sources: dict[str, str] = {}
    for target in TARGET_SOURCES:
        for path in _swift_sources(root, target):
            sources[path.relative_to(root).as_posix()] = _read(path)
    return sources


def _field(body: str, name: str) -> str | None:
    # Inline objects keep every field on one line (`isa = ...; fileRef = ...;`),
    # so a start-of-line pattern never sees fileRef or path. The lookbehind
    # avoids matching the tail of productName.
    match = re.search(rf"(?:^|[\s;]){re.escape(name)} = ([^;]+);", body, re.M)
    if match is None:
        return None
    value = re.sub(r"/\*.*?\*/", "", match.group(1))
    return value.strip().strip('"')


def _parse_objects(project: str) -> dict[str, str]:
    objects = {match.group(1): match.group(2) for match in _OBJECT_RE.finditer(project)}
    for match in _INLINE_RE.finditer(project):
        objects.setdefault(match.group(1), match.group(2))
    return objects


def _bundle_findings(objects: dict[str, str]) -> list[str]:
    groups: dict[str, dict[str, str | None]] = {}
    file_refs: dict[str, dict[str, str | None]] = {}
    build_files: dict[str, str] = {}
    resource_ids: set[str] = set()
    parent: dict[str, str] = {}

    for object_id, body in objects.items():
        kind = _field(body, "isa")
        if kind == "PBXGroup":
            groups[object_id] = {"path": _field(body, "path"), "sourceTree": _field(body, "sourceTree")}
            for child in re.findall(r"([A-Z0-9]{24}) /\*", body):
                parent[child] = object_id
        elif kind == "PBXFileReference":
            file_refs[object_id] = {
                "path": _field(body, "path"),
                "sourceTree": _field(body, "sourceTree"),
            }
        elif kind == "PBXBuildFile":
            ref = _field(body, "fileRef")
            if ref:
                build_files[object_id] = ref
        elif kind == "PBXResourcesBuildPhase":
            resource_ids.update(re.findall(r"([A-Z0-9]{24}) /\*", body))

    bundled_refs = {build_files[item] for item in resource_ids if item in build_files}

    def project_relative(file_id: str) -> str:
        ref = file_refs[file_id]
        leaf = ref.get("path") or ""
        if ref.get("sourceTree") == "SOURCE_ROOT":
            return leaf
        parts = [leaf] if leaf else []
        group_id = parent.get(file_id)
        seen: set[str] = set()
        while group_id and group_id not in seen:
            seen.add(group_id)
            group = groups.get(group_id, {})
            path = group.get("path")
            if path:
                parts.append(path)
            if group.get("sourceTree") == "SOURCE_ROOT":
                break
            group_id = parent.get(group_id)
        parts.reverse()
        return "/".join(parts)

    bundled: set[str] = set()
    for file_id, ref in file_refs.items():
        if file_id not in bundled_refs:
            continue
        if (ref.get("path") or "").endswith("PrivacyInfo.xcprivacy"):
            bundled.add(str(Path("ForgeSwift") / project_relative(file_id)))

    findings = []
    for target, rel in sorted(MANIFESTS.items()):
        if rel not in bundled:
            findings.append(
                f"[{target}] {rel} is not in a Copy Bundle Resources phase, "
                "so App Store Connect never sees the manifest"
            )
    return findings


def _info_plist_findings(root: Path, objects: dict[str, str]) -> list[str]:
    findings: list[str] = []
    target_body = None
    for body in objects.values():
        if "isa = PBXNativeTarget;" in body and _field(body, "name") == "ForgeSwift":
            target_body = body
            break
    if target_body is None:
        return ["ForgeSwift target not found in project.pbxproj"]

    list_id = _field(target_body, "buildConfigurationList")
    list_body = objects.get(list_id or "", "")
    config_ids = re.findall(r"([A-Z0-9]{24}) /\*", list_body)
    if not config_ids:
        findings.append("ForgeSwift target has no build configurations")
    for config_id in config_ids:
        body = objects.get(config_id, "")
        name = _field(body, "name") or config_id
        info = _field(body, "INFOPLIST_FILE")
        if info != INFO_ADD:
            findings.append(
                f"ForgeSwift {name} INFOPLIST_FILE is {info!r}, not {INFO_ADD}. "
                "UIBackgroundModes in Info-Add.plist would not ship."
            )

    info_path = root / APP_INFO_ADD
    push_enabled = False
    modes: list[str] = []
    if not info_path.is_file():
        findings.append(f"{APP_INFO_ADD} is missing")
    else:
        try:
            parsed = load_plist(_read(info_path))
        except (plistlib.InvalidFileException, ValueError, OSError, UnicodeError) as exc:
            findings.append(f"{APP_INFO_ADD} is not a plist: {exc}")
        else:
            push_enabled = parsed.get(PUSH_FLAG) is True
            raw_modes = parsed.get("UIBackgroundModes") or []
            if not isinstance(raw_modes, list) or not all(isinstance(mode, str) for mode in raw_modes):
                findings.append(f"{APP_INFO_ADD} UIBackgroundModes is not an array of strings")
            else:
                modes = raw_modes

    subscription = _read(root / SUBSCRIPTION) if (root / SUBSCRIPTION).is_file() else ""
    handler = _read(root / HANDLER) if (root / HANDLER).is_file() else ""
    findings.extend(gate_findings(subscription))
    findings.extend(stray_subscription_findings(_app_swift_sources(root)))
    findings.extend(
        background_findings(
            modes,
            subscription,
            handler,
            sleep_audio_present=(root / SLEEP_AUDIO).is_file(),
            push_enabled=push_enabled,
        )
    )
    findings.extend(registration_findings(handler, push_enabled=push_enabled))
    return findings


def _target_findings(root: Path) -> list[str]:
    findings: list[str] = []
    for target in sorted(TARGET_SOURCES):
        texts: dict[str, str] = {}
        for path in _swift_sources(root, target):
            rel = path.relative_to(root).as_posix()
            try:
                texts[rel] = _read(path)
            except (OSError, UnicodeError) as exc:
                findings.append(f"{rel}: {exc}")
        stripped = {rel: strip_swift_comments(text) for rel, text in texts.items()}
        boot = boot_files_in(texts)
        leaks = [rel for rel in boot if LEAK_RE.search(stripped[rel])]
        uses_app_group = any(APP_GROUP_RE.search(text) for text in stripped.values())
        uses_standard = any(STANDARD_RE.search(text) for text in stripped.values())
        manifest_rel = MANIFESTS.get(target)
        needs_manifest = bool(boot or uses_app_group or uses_standard)
        if manifest_rel is None:
            if needs_manifest:
                findings.append(
                    f"[{target}] uses a required-reason API and has no PrivacyInfo.xcprivacy"
                )
            continue
        manifest_path = root / manifest_rel
        if not manifest_path.is_file():
            findings.append(f"[{target}] privacy manifest missing at {manifest_rel}")
            continue
        try:
            manifest = load_plist(_read(manifest_path))
        except (plistlib.InvalidFileException, ValueError, OSError, UnicodeError) as exc:
            findings.append(f"{manifest_rel}: {exc}")
            continue
        findings.extend(
            manifest_findings(
                target,
                manifest,
                uses_app_group=uses_app_group,
                uses_standard_defaults=uses_standard,
                boot_files=boot,
                boot_leaks=leaks,
            )
        )
    return findings


def evaluate(root: Path | None = None) -> list[str]:
    root = Path(root) if root is not None else ROOT
    project_path = root / PROJECT
    if not project_path.is_file():
        project_findings = [f"{PROJECT} is missing"]
    else:
        objects = _parse_objects(_read(project_path))
        project_findings = _info_plist_findings(root, objects) + _bundle_findings(objects)
    return _target_findings(root) + project_findings


def main() -> int:
    findings = evaluate(ROOT)
    if findings:
        print("Privacy manifest / silent-push gate failed:\n")
        for item in findings:
            print(f"  {item}")
        print(f"\n{len(findings)} finding(s).")
        return 1
    print(
        "check-privacy-manifests: required-reason manifests match the call sites, "
        "and partner-cycle silent push stays off unless "
        f"{PUSH_FLAG} is true"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
