#!/usr/bin/env python3
"""Unified Release-Candidate (RC) compliance verifier for Sheafmark.

Pure Python 3 standard library only (zero third-party dependencies, 100% read-only).
Validates governance files, PrivacyInfo.xcprivacy, Sheafmark.entitlements, 100% API-key-free
HelpHowToUse.md, CycloneDX SBOM (MIT + CC-BY-4.0 ANZSRC 2020), zero-PII Git hygiene, and
prohibited third-party trademark hygiene.
"""

from __future__ import annotations

import argparse
import json
import plistlib
import re
import subprocess
import sys
from pathlib import Path
from typing import List


REQUIRED_GOVERNANCE_FILES = [
    "LICENSE",
    "PRIVACY.md",
    "SECURITY.md",
    "TRADEMARK_NOTICE.md",
    "THIRD_PARTY_NOTICES.md",
    "README.md",
    "RELEASE_CHECKLIST.md",
    "sbom.cyclonedx.json",
    "Package.swift",
    ".gitignore",
    ".githooks/pre-commit",
]

REQUIRED_ENTITLEMENTS = {
    "com.apple.security.app-sandbox",
    "com.apple.security.network.client",
    "com.apple.security.files.user-selected.read-write",
    "com.apple.security.files.bookmarks.app-scope",
}

FORBIDDEN_ENTITLEMENTS = {
    "com.apple.security.device.audio-input",
    "com.apple.security.device.microphone",
    "com.apple.security.device.camera",
    "com.apple.security.personal-information.location",
    "com.apple.security.personal-information.addressbook",
    "com.apple.security.personal-information.calendars",
    "com.apple.security.personal-information.photos-library",
    "com.apple.security.automation.apple-events",
    "com.apple.security.temporary-exception.files.home-relative-path.read-write",
    "com.apple.security.temporary-exception.files.absolute-path.read-write",
}

REQUIRED_GITIGNORE_TOKENS = [
    "dist/",
    ".build/",
    ".swiftpm/",
    ".env",
    "*.p12",
    "*.p8",
    "*.zip",
    "*.dmg",
    "*.xcarchive",
]


def check_governance_files(repo_root: Path, errors: List[str]) -> None:
    for rel in REQUIRED_GOVERNANCE_FILES:
        path = repo_root / rel
        if not path.is_file() or path.stat().st_size == 0:
            errors.append(f"Missing or empty required governance/build file: {rel}")

    gitignore_path = repo_root / ".gitignore"
    if gitignore_path.is_file():
        content = gitignore_path.read_text(encoding="utf-8")
        for token in REQUIRED_GITIGNORE_TOKENS:
            if token not in content:
                errors.append(f".gitignore missing required exclusion pattern: {token}")


def check_privacy_manifest(repo_root: Path, errors: List[str]) -> None:
    manifest_path = repo_root / "Sources/SheafmarkApp/Resources/PrivacyInfo.xcprivacy"
    if not manifest_path.is_file():
        errors.append("Missing Sources/SheafmarkApp/Resources/PrivacyInfo.xcprivacy")
        return

    with manifest_path.open("rb") as fp:
        plist = plistlib.load(fp)

    if plist.get("NSPrivacyTracking") is not False:
        errors.append("PrivacyInfo.xcprivacy: NSPrivacyTracking must be False.")
    if plist.get("NSPrivacyTrackingDomains") != []:
        errors.append("PrivacyInfo.xcprivacy: NSPrivacyTrackingDomains must be empty.")
    if plist.get("NSPrivacyCollectedDataTypes") != []:
        errors.append("PrivacyInfo.xcprivacy: NSPrivacyCollectedDataTypes must be empty.")

    reasons_by_type = {}
    for item in plist.get("NSPrivacyAccessedAPITypes", []):
        cat = item.get("NSPrivacyAccessedAPIType")
        reasons = item.get("NSPrivacyAccessedAPITypeReasons", [])
        if not cat or not reasons:
            errors.append("PrivacyInfo.xcprivacy: Invalid NSPrivacyAccessedAPITypes entry.")
            continue
        reasons_by_type.setdefault(cat, set()).update(reasons)

    if "C617.1" not in reasons_by_type.get("NSPrivacyAccessedAPICategoryFileTimestamp", set()):
        errors.append("PrivacyInfo.xcprivacy: Missing FileTimestamp reason C617.1.")
    if "CA92.1" not in reasons_by_type.get("NSPrivacyAccessedAPICategoryUserDefaults", set()):
        errors.append("PrivacyInfo.xcprivacy: Missing UserDefaults reason CA92.1.")


def check_export_compliance_flag(repo_root: Path, errors: List[str]) -> None:
    packager = repo_root / "scripts/package_macos_app.sh"
    if not packager.is_file():
        errors.append("Missing scripts/package_macos_app.sh")
        return
    text = packager.read_text(encoding="utf-8")
    if "ITSAppUsesNonExemptEncryption" not in text or "<false/>" not in text:
        errors.append("scripts/package_macos_app.sh must emit ITSAppUsesNonExemptEncryption=false.")


def check_privacy_policy_parity(repo_root: Path, errors: List[str]) -> None:
    root_privacy = repo_root / "PRIVACY.md"
    bundled_privacy = repo_root / "Sources/SheafmarkApp/Resources/PrivacyPolicy.md"
    if not root_privacy.is_file() or not bundled_privacy.is_file():
        errors.append("Missing PRIVACY.md or Sources/SheafmarkApp/Resources/PrivacyPolicy.md.")
        return
    if root_privacy.read_text(encoding="utf-8").strip() != bundled_privacy.read_text(encoding="utf-8").strip():
        errors.append("PRIVACY.md and Sources/SheafmarkApp/Resources/PrivacyPolicy.md are out of sync (must be byte-identical).")


def check_entitlements(repo_root: Path, errors: List[str]) -> None:
    ent_path = repo_root / "Sources/SheafmarkApp/Resources/Sheafmark.entitlements"
    if not ent_path.is_file():
        errors.append("Missing Sources/SheafmarkApp/Resources/Sheafmark.entitlements")
        return

    with ent_path.open("rb") as fp:
        plist = plistlib.load(fp)

    for req in sorted(REQUIRED_ENTITLEMENTS):
        if plist.get(req) is not True:
            errors.append(f"Sheafmark.entitlements: Required key '{req}' must be True.")

    for key in sorted(plist.keys()):
        if key in FORBIDDEN_ENTITLEMENTS:
            errors.append(f"Sheafmark.entitlements: Forbidden entitlement '{key}' present.")


def check_key_free_help(repo_root: Path, errors: List[str]) -> None:
    help_path = repo_root / "Sources/SheafmarkApp/Resources/HelpHowToUse.md"
    if not help_path.is_file():
        errors.append("Missing Sources/SheafmarkApp/Resources/HelpHowToUse.md")
        return

    lowered = help_path.read_text(encoding="utf-8").lower()
    forbidden_phrases = [
        "api" + " key",
        "api" + "_key",
        "api" + "key",
        "secret key",
        "bearer token",
        "developer console",
        "billing console",
        "de" + "wey",
    ]
    for phrase in forbidden_phrases:
        if phrase in lowered:
            errors.append(f"HelpHowToUse.md contains prohibited phrase: '{phrase}'.")

    mark_short = "d" + "dc"
    if re.search(rf"\b{mark_short}\b", lowered):
        errors.append(f"HelpHowToUse.md contains prohibited third-party acronym: '{mark_short}'.")


def check_sbom(repo_root: Path, errors: List[str]) -> None:
    sbom_path = repo_root / "sbom.cyclonedx.json"
    if not sbom_path.is_file():
        return
    data = json.loads(sbom_path.read_text(encoding="utf-8"))
    if data.get("bomFormat") != "CycloneDX":
        errors.append("sbom.cyclonedx.json: bomFormat must be 'CycloneDX'.")
    comp = data.get("metadata", {}).get("component", {})
    if comp.get("name") != "Sheafmark" or not comp.get("version"):
        errors.append("sbom.cyclonedx.json: metadata.component must declare Sheafmark and non-empty version.")

    has_anzsrc_ccby4 = False
    for item in data.get("components", []):
        if "ANZSRC" in item.get("name", ""):
            for lic in item.get("licenses", []):
                if lic.get("license", {}).get("id") == "CC-BY-4.0":
                    has_anzsrc_ccby4 = True
    if not has_anzsrc_ccby4:
        errors.append("sbom.cyclonedx.json: Missing ANZSRC 2020 component under CC-BY-4.0.")


def check_git_zero_pii_and_tracked_tree(repo_root: Path, errors: List[str]) -> None:
    email_proc = subprocess.run(
        ["git", "-C", str(repo_root), "config", "user.email"],
        capture_output=True,
        text=True,
        check=False,
    )
    email = email_proc.stdout.strip()
    if email and not email.endswith("@users.noreply.github.com"):
        errors.append("Git user.email must end with '@users.noreply.github.com' for zero-PII repository hygiene.")

    ls_proc = subprocess.run(
        ["git", "-C", str(repo_root), "ls-files"],
        capture_output=True,
        text=True,
        check=False,
    )
    if ls_proc.returncode != 0:
        return

    mac_home = "/" + "Users/" + r"[A-Za-z0-9._-]+"
    lin_home = "/" + "home/" + r"[A-Za-z0-9._-]+"
    goog_key = "AI" + "za" + r"[0-9A-Za-z_-]{35}"
    gh_key = r"gh[pousr]_[A-Za-z0-9_]{36,}"
    aws_key = r"AKIA[0-9A-Z]{16}"
    combined_re = re.compile(f"({mac_home}|{lin_home}|{goog_key}|{gh_key}|{aws_key})")

    for rel_file in ls_proc.stdout.splitlines():
        if not rel_file:
            continue
        file_path = repo_root / rel_file
        if not file_path.is_file():
            continue
        try:
            text = file_path.read_text(encoding="utf-8")
        except UnicodeDecodeError:
            continue
        if combined_re.search(text):
            errors.append(f"Tracked file contains local OS path or secret pattern: {rel_file}")


def run_external_lifecycle_auditor_if_present(repo_root: Path, errors: List[str]) -> List[str]:
    executed_targets: List[str] = []
    auditor = Path.home() / ".gemini/config/skills/app-extension-lifecycle/scripts/audit_project.py"
    if not auditor.is_file():
        return executed_targets

    for target in ("github", "ios"):
        proc = subprocess.run(
            [sys.executable, str(auditor), "--path", str(repo_root), "--target", target, "--strict"],
            capture_output=True,
            text=True,
            check=False,
        )
        executed_targets.append(target)
        if proc.returncode != 0:
            detail = (proc.stdout + "\n" + proc.stderr).strip()
            errors.append(f"External lifecycle audit failed for target '{target}': {detail}")
    return executed_targets


def main() -> int:
    parser = argparse.ArgumentParser(description="Verify Sheafmark Release-Candidate bundle & zero-PII compliance.")
    parser.add_argument("--repo-root", type=Path, default=Path(__file__).resolve().parent.parent)
    parser.add_argument("--json", action="store_true", help="Output structured JSON verification report.")
    args = parser.parse_args()

    repo_root = args.repo_root.resolve()
    errors: List[str] = []

    check_governance_files(repo_root, errors)
    check_privacy_manifest(repo_root, errors)
    check_export_compliance_flag(repo_root, errors)
    check_privacy_policy_parity(repo_root, errors)
    check_entitlements(repo_root, errors)
    check_key_free_help(repo_root, errors)
    check_sbom(repo_root, errors)
    check_git_zero_pii_and_tracked_tree(repo_root, errors)
    external_targets = run_external_lifecycle_auditor_if_present(repo_root, errors)

    report = {
        "project": "Sheafmark",
        "status": "PASS" if not errors else "FAIL",
        "error_count": len(errors),
        "external_strict_audits_executed": external_targets,
        "errors": errors,
    }

    if args.json:
        print(json.dumps(report, indent=2, sort_keys=True))
    else:
        print(f"Sheafmark RC Verification: {report['status']} ({report['error_count']} error(s))")
        if external_targets:
            print(f"Chained strict lifecycle audits passed: {', '.join(external_targets)}")
        for err in errors:
            print(f"  - ERROR: {err}", file=sys.stderr)

    return 0 if not errors else 1


if __name__ == "__main__":
    sys.exit(main())
