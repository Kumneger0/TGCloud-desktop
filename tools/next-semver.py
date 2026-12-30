#!/usr/bin/env python3
"""Compute the next SemVer release tag from Conventional Commits.

Default pre-1.0 (0.x) policy:
  - Breaking changes (`type!:` or `BREAKING CHANGE:`) and `feat:` bump MINOR.
  - `fix:` and other commits bump PATCH.
  - Never jumps to v1.0.0 unless `--promote-v1` (or explicit `v1.0.0`) is passed.
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path
from typing import List, Optional, Tuple

SEMVER_RE = re.compile(r"^v?(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?$")
CONVENTIONAL_RE = re.compile(r"^([a-zA-Z]+)(?:\(([^)]*)\))?(!)?:\s*(.+)$")
BREAKING_FOOTER_RE = re.compile(r"^BREAKING[ -]CHANGE:\s*(.+)", re.MULTILINE)


def parse_semver(tag: str) -> Tuple[int, int, int, Optional[str]]:
    m = SEMVER_RE.match(tag.strip())
    if not m:
        raise ValueError(f"invalid SemVer tag: {tag!r}")
    return int(m.group(1)), int(m.group(2)), int(m.group(3)), m.group(4)


def run_git(args: List[str]) -> str:
    res = subprocess.run(["git", *args], check=True, text=True, capture_output=True)
    return res.stdout


def find_latest_semver_tag() -> Optional[str]:
    out = run_git(["tag", "--list", "v*", "--sort=-v:refname"])
    for line in out.splitlines():
        tag = line.strip()
        if SEMVER_RE.match(tag) and "-" not in tag:
            return tag
    return None


def collect_commits(from_tag: Optional[str]) -> List[Tuple[str, str, str]]:
    """Return list of (short_sha, subject, body) tuples."""
    rev_range = f"{from_tag}..HEAD" if from_tag else "HEAD"
    sep_rec = "\x1e"
    sep_fld = "\x1f"
    fmt = f"%h{sep_fld}%s{sep_fld}%b{sep_rec}"
    raw = run_git(["log", rev_range, f"--format={fmt}"])
    commits: List[Tuple[str, str, str]] = []
    for rec in raw.split(sep_rec):
        rec = rec.strip("\n\r")
        if not rec:
            continue
        parts = rec.split(sep_fld, 2)
        if len(parts) < 3:
            continue
        commits.append((parts[0].strip(), parts[1].strip(), parts[2].strip()))
    return commits


def classify_commits(
    commits: List[Tuple[str, str, str]],
) -> Tuple[List[str], List[str], List[str], List[str]]:
    breaking: List[str] = []
    features: List[str] = []
    fixes: List[str] = []
    other: List[str] = []

    for sha, subject, body in commits:
        entry = f"- {subject} (`{sha}`)"
        m = CONVENTIONAL_RE.match(subject)
        has_breaking_footer = bool(BREAKING_FOOTER_RE.search(body))
        is_breaking = bool(m and m.group(3) == "!") or has_breaking_footer
        ctype = m.group(1).lower() if m else ""

        if is_breaking:
            breaking.append(entry)
        elif ctype == "feat":
            features.append(entry)
        elif ctype == "fix":
            fixes.append(entry)
        else:
            other.append(entry)
    return breaking, features, fixes, other


def compute_next_version(
    prev_tag: Optional[str],
    commits: List[Tuple[str, str, str]],
    mode: str,
    explicit_version: str = "",
    promote_v1: bool = False,
) -> Tuple[str, str]:
    """Return (next_tag, bump_kind)."""
    if mode == "explicit":
        if not explicit_version.strip():
            raise ValueError("--explicit-version is required when --mode explicit")
        raw = explicit_version.strip()
        normalized = raw if raw.startswith("v") else f"v{raw}"
        parse_semver(normalized)
        return normalized, "explicit"

    if promote_v1:
        if prev_tag:
            major, _, _, _ = parse_semver(prev_tag)
            if major >= 1:
                raise ValueError(f"already at >= v1.0.0 ({prev_tag}); cannot promote to v1.0.0")
        return "v1.0.0", "promote-v1"

    if not prev_tag:
        if mode == "major":
            return "v1.0.0", "major"
        return "v0.1.0", "initial"

    major, minor, patch, _ = parse_semver(prev_tag)

    if mode == "patch":
        return f"v{major}.{minor}.{patch + 1}", "patch"
    if mode == "minor":
        return f"v{major}.{minor + 1}.0", "minor"
    if mode == "major":
        if major == 0:
            raise ValueError(
                f"refusing major bump from {prev_tag} in 0.x experimental mode; "
                "pass --promote-v1 when ready for v1.0.0"
            )
        return f"v{major + 1}.0.0", "major"

    if mode != "auto":
        raise ValueError(f"unknown mode: {mode!r}")

    if not commits:
        raise ValueError(f"no commits found since {prev_tag}; nothing to release")

    breaking, features, _, _ = classify_commits(commits)
    if major == 0:
        if breaking or features:
            return f"v0.{minor + 1}.0", "minor"
        return f"v0.{minor}.{patch + 1}", "patch"

    if breaking:
        return f"v{major + 1}.0.0", "major"
    if features:
        return f"v{major}.{minor + 1}.0", "minor"
    return f"v{major}.{minor}.{patch + 1}", "patch"


def render_notes(
    prev_tag: Optional[str],
    next_tag: str,
    bump: str,
    commits: List[Tuple[str, str, str]],
) -> str:
    breaking, features, fixes, other = classify_commits(commits)
    lines = [f"## TGCloud {next_tag}", ""]
    if prev_tag:
        lines.append(f"Bump: `{bump}` (from `{prev_tag}`)")
    else:
        lines.append(f"Initial release (`{bump}`)")
    lines.append("")

    sections = [
        ("Breaking Changes", breaking),
        ("Features", features),
        ("Fixes", fixes),
        ("Other Changes", other),
    ]
    any_written = False
    for title, items in sections:
        if not items:
            continue
        any_written = True
        lines.append(f"### {title}")
        lines.extend(items)
        lines.append("")
    if not any_written:
        lines.append("No commits recorded.")
        lines.append("")
    lines.append("### Linux Packages")
    lines.append("- Portable archive: `.tar.gz` (bundles `tgcloud`, `telegram-bot-api`, `libtdjson.so`, `libwgpu_native.so`)")
    lines.append("- Debian / Ubuntu: `.deb` (`sudo apt install ./tgcloud_*.deb`)")
    lines.append("- Universal AppImage: `.AppImage` (`chmod +x` and run)")
    lines.append("- Checksums: `SHA256SUMS.txt`")
    lines.append("")
    return "\n".join(lines)


def run_self_test() -> int:
    # First release with no prior tag
    assert compute_next_version(None, [("a", "feat: init", "")], "auto") == ("v0.1.0", "initial")
    # 0.x experimental mode rules
    assert compute_next_version("v0.1.0", [("a", "fix: crash", "")], "auto") == ("v0.1.1", "patch")
    assert compute_next_version("v0.1.0", [("a", "chore: docs", "")], "auto") == ("v0.1.1", "patch")
    assert compute_next_version("v0.1.0", [("a", "feat: preview", "")], "auto") == ("v0.2.0", "minor")
    assert compute_next_version("v0.1.0", [("a", "feat!: new config", "")], "auto") == ("v0.2.0", "minor")
    assert compute_next_version(
        "v0.1.0",
        [("a", "refactor: storage", "BREAKING CHANGE: format changed")],
        "auto",
    ) == ("v0.2.0", "minor")
    # Explicit promotion to v1.0.0
    assert compute_next_version("v0.2.3", [], "auto", promote_v1=True) == ("v1.0.0", "promote-v1")
    # Post-1.0 standard SemVer
    assert compute_next_version("v1.2.3", [("a", "feat!: drop flag", "")], "auto") == ("v2.0.0", "major")
    assert compute_next_version("v1.2.3", [("a", "feat: add sync", "")], "auto") == ("v1.3.0", "minor")
    assert compute_next_version("v1.2.3", [("a", "fix: typo", "")], "auto") == ("v1.2.4", "patch")
    # Explicit version override
    assert compute_next_version("v0.1.0", [], "explicit", explicit_version="0.2.0-rc.1") == (
        "v0.2.0-rc.1",
        "explicit",
    )
    # Guard against accidental major bump in 0.x
    try:
        compute_next_version("v0.2.0", [], "major")
        raise AssertionError("expected major bump refusal on 0.x")
    except ValueError:
        pass
    notes = render_notes("v0.1.0", "v0.2.0", "minor", [("abc1234", "feat!: change", "")])
    assert "### Breaking Changes" in notes
    assert "v0.2.0" in notes
    print("ok: next-semver self-test passed")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Compute next TGCloud SemVer tag")
    parser.add_argument(
        "--mode",
        choices=["auto", "patch", "minor", "major", "explicit"],
        default="auto",
    )
    parser.add_argument("--explicit-version", default="")
    parser.add_argument("--promote-v1", action="store_true")
    parser.add_argument("--from-tag", default="")
    parser.add_argument("--write-notes", default="")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()

    if args.self_test:
        return run_self_test()

    prev_tag = args.from_tag.strip() or find_latest_semver_tag()
    commits = collect_commits(prev_tag)
    try:
        next_tag, bump = compute_next_version(
            prev_tag=prev_tag,
            commits=commits,
            mode=args.mode,
            explicit_version=args.explicit_version,
            promote_v1=args.promote_v1,
        )
    except ValueError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1

    if args.write_notes:
        notes = render_notes(prev_tag, next_tag, bump, commits)
        Path(args.write_notes).write_text(notes, encoding="utf-8")

    print(f"PREV_TAG={prev_tag or ''}")
    print(f"NEXT_TAG={next_tag}")
    print(f"NEXT_VERSION={next_tag.lstrip('v')}")
    print(f"BUMP={bump}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
