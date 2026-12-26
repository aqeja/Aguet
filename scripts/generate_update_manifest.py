#!/usr/bin/env python3
"""Generates Aguet's static `latest.json` update manifest from pubspec.yaml,
app_changelog.dart, and the built APK artifact."""

from __future__ import annotations

import argparse
import datetime
import json
import re
from pathlib import Path


def parse_pubspec_version(pubspec_path: Path) -> tuple[str, int]:
    text = pubspec_path.read_text(encoding="utf-8")
    m = re.search(r"^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$", text, re.MULTILINE)
    if not m:
        raise ValueError(f"Could not parse version: X.Y.Z+B from {pubspec_path}")
    return m.group(1), int(m.group(2))


def parse_latest_changelog(changelog_path: Path) -> tuple[str, list[str], list[str]]:
    text = changelog_path.read_text(encoding="utf-8")
    first_entry = re.search(
        r"AppChangelogEntry\((.*?)\),\s*(?:AppChangelogEntry\(|\];)",
        text,
        re.DOTALL,
    )
    if not first_entry:
        return datetime.date.today().isoformat(), [], []
    block = first_entry.group(1)

    date_m = re.search(r"date:\s*'([^']+)'", block)
    date_str = date_m.group(1) if date_m else datetime.date.today().isoformat()

    def extract_list(field: str) -> list[str]:
        lm = re.search(rf"{field}:\s*\[(.*?)\]", block, re.DOTALL)
        if not lm:
            return []
        raw_items = re.findall(r"'((?:\\'|[^'])*)'", lm.group(1))
        return [item.replace("\\'", "'").strip() for item in raw_items if item.strip()]

    return date_str, extract_list("highlightsZh"), extract_list("highlightsEn")


def main() -> None:
    parser = argparse.ArgumentParser(description="Generate Aguet latest.json update manifest")
    parser.add_argument("--apk", required=True, help="Path to built APK file")
    parser.add_argument("--output", required=True, help="Output path for latest.json")
    parser.add_argument("--download-url", required=True, help="Primary/public APK download URL")
    parser.add_argument("--lan-download-url", default="", help="Optional LAN direct APK download URL")
    args = parser.parse_args()

    repo_root = Path(__file__).resolve().parent.parent
    version, build_number = parse_pubspec_version(repo_root / "pubspec.yaml")
    release_date, zh_notes, en_notes = parse_latest_changelog(
        repo_root / "lib/core/app_info/app_changelog.dart"
    )
    apk_path = Path(args.apk)
    apk_size = apk_path.stat().st_size if apk_path.exists() else 0

    payload: dict[str, object] = {
        "version": version,
        "buildNumber": build_number,
        "releaseDate": release_date,
        "apkSizeBytes": apk_size,
        "downloadUrl": args.download_url.strip(),
        "changelogZh": zh_notes,
        "changelogEn": en_notes,
    }
    if args.lan_download_url.strip():
        payload["lanDownloadUrl"] = args.lan_download_url.strip()

    out_path = Path(args.output)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(
        json.dumps(payload, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    print(f"==> Generated update manifest {out_path} (v{version}+{build_number}, {apk_size} bytes)")


if __name__ == "__main__":
    main()
