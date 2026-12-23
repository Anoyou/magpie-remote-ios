#!/usr/bin/env python3
"""magpie 上游跟进：对比 yetone/magpie 最新发布版与 App 的 testedHostVersion。

用法:
  python3 scripts/magpie_upstream.py                 # Markdown 报告
  python3 scripts/magpie_upstream.py --json          # JSON
  python3 scripts/magpie_upstream.py --latest-tag v0.1.6760
  python3 scripts/magpie_upstream.py --releases-json FILE
  python3 scripts/magpie_upstream.py --bump v0.1.6760
  python3 scripts/magpie_upstream.py --selftest
"""
from __future__ import annotations

import json
import os
import re
import sys
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
_DEFAULT_COMPAT = ROOT / "MagpieRemoteCore" / "Sources" / "MagpieRemoteCore" / "MagpieCompatibility.swift"
COMPAT = Path(os.environ["MAGPIE_COMPAT_FILE"]) if os.environ.get("MAGPIE_COMPAT_FILE") else _DEFAULT_COMPAT
RELEASES_URL = "https://api.github.com/repos/yetone/magpie/releases?per_page=100"
LATEST_URL = "https://api.github.com/repos/yetone/magpie/releases/latest"


def parse_version(text):
    core = text.strip().lstrip("vV")
    hit = re.match(r"(\d+)\.(\d+)(?:\.(\d+))?", core)
    if not hit:
        return None
    return (int(hit.group(1)), int(hit.group(2)), int(hit.group(3) or 0))


def version_text(value):
    return "%d.%d.%d" % value


def parse_compat(text):
    def grab(name):
        hit = re.search(name + r"\s*=\s*SemanticVersion\((\d+),\s*(\d+),\s*(\d+)\)", text)
        if not hit:
            raise SystemExit("MagpieCompatibility.swift 里找不到 " + name)
        return (int(hit.group(1)), int(hit.group(2)), int(hit.group(3)))

    return grab("minimumHostVersion"), grab("testedHostVersion")


def fetch_json(url):
    request = urllib.request.Request(url, headers={
        "Accept": "application/vnd.github+json",
        "User-Agent": "magpie-remote-upstream-check",
    })
    with urllib.request.urlopen(request, timeout=20) as response:
        return json.load(response)


def load_releases(args):
    if args.releases_json:
        return json.loads(Path(args.releases_json).read_text(encoding="utf-8"))
    try:
        data = fetch_json(RELEASES_URL)
        return data if isinstance(data, list) else []
    except Exception:
        return []


def fetch_latest_tag(args):
    if args.latest_tag:
        return args.latest_tag.strip()
    try:
        data = fetch_json(LATEST_URL)
        tag = data.get("tag_name") if isinstance(data, dict) else None
        if tag:
            return tag
    except Exception:
        pass
    raise SystemExit("无法获取 magpie 最新发布版；可用 --latest-tag 指定")


def build_report(latest_tag, tested, minimum, releases):
    latest = parse_version(latest_tag)
    if latest is None:
        raise SystemExit("无法解析版本号：" + latest_tag)
    newer = []
    for release in releases:
        tag = release.get("tag_name") or ""
        parsed = parse_version(tag)
        if parsed and parsed > tested and not release.get("draft"):
            newer.append({
                "tag": tag,
                "name": release.get("name") or tag,
                "published": (release.get("published_at") or "")[:10],
                "url": release.get("html_url") or "",
                "body": (release.get("body") or "").strip(),
            })
    newer.sort(key=lambda item: parse_version(item["tag"]) or (0, 0, 0))
    return {
        "latest": latest_tag,
        "tested": version_text(tested),
        "minimum": version_text(minimum),
        "behind": latest > tested,
        "releases": newer,
    }


def markdown(report):
    lines = ["## magpie 上游跟进", ""]
    lines.append("- 最新发布：`%s`" % report["latest"])
    lines.append("- App 最近已验证：`%s`（testedHostVersion）" % report["tested"])
    lines.append("- App 最低要求：`%s`（minimumHostVersion）" % report["minimum"])
    if report["behind"]:
        lines.append("- 结论：**落后上游**（%s → %s，中间 %d 个发布）" % (
            report["tested"], report["latest"], len(report["releases"])))
    else:
        lines.append("- 结论：已跟上最新发布")
    if report["releases"]:
        lines.append("")
        lines.append("### 新增发布")
        for release in report["releases"][-20:]:
            lines.append("- `%s`（%s）%s" % (release["tag"], release["published"], release["name"]))
            if release["url"]:
                lines.append("  %s" % release["url"])
            body = release["body"].replace("\r\n", "\n").strip()
            if body:
                excerpt = "\n".join(body.splitlines()[:12])
                if len(excerpt) > 1200:
                    excerpt = excerpt[:1200] + "…"
                lines.extend("  " + line for line in excerpt.splitlines())
    return "\n".join(lines)


def bump(tested_text):
    version = parse_version(tested_text)
    if version is None:
        raise SystemExit("无法解析版本号：" + tested_text)
    text = COMPAT.read_text(encoding="utf-8")
    new_line = "public static let testedHostVersion = SemanticVersion(%d, %d, %d)" % version
    updated, count = re.subn(
        r"public static let testedHostVersion = SemanticVersion\(\d+,\s*\d+,\s*\d+\)",
        new_line,
        text,
    )
    if count != 1:
        raise SystemExit("没有找到唯一的 testedHostVersion 定义")
    COMPAT.write_text(updated, encoding="utf-8")
    print("testedHostVersion -> " + version_text(version))


def selftest():
    assert parse_version("v0.1.6760") == (0, 1, 6760)
    assert parse_version("0.1.2438") == (0, 1, 2438)
    assert parse_version("nonsense") is None
    releases = [
        {"tag_name": "v0.1.2438", "name": "old", "published_at": "2026-10-31T00:00:00Z", "html_url": "", "body": ""},
        {"tag_name": "v0.1.6760", "name": "new", "published_at": "2026-12-19T00:00:00Z", "html_url": "", "body": "- feat x"},
        {"tag_name": "v0.1.6800", "name": "draft", "draft": True},
    ]
    report = build_report("v0.1.6760", (0, 1, 2438), (0, 1, 2438), releases)
    assert report["behind"] is True
    assert [item["tag"] for item in report["releases"]] == ["v0.1.6760"]
    text = markdown(report)
    assert "落后上游" in text and "v0.1.6760" in text
    same = build_report("v0.1.2438", (0, 1, 2438), (0, 1, 2438), releases)
    assert same["behind"] is False
    minimum, tested = parse_compat(COMPAT.read_text(encoding="utf-8"))
    assert minimum <= tested
    print("selftest ok")
    return 0


def main(argv):
    class Args:
        json = False
        selftest = False
        latest_tag = None
        releases_json = None
        bump = None

    args = Args()
    index = 0
    while index < len(argv):
        item = argv[index]
        if item == "--json":
            args.json = True
        elif item == "--selftest":
            args.selftest = True
        elif item == "--latest-tag" and index + 1 < len(argv):
            args.latest_tag = argv[index + 1]
            index += 1
        elif item == "--releases-json" and index + 1 < len(argv):
            args.releases_json = argv[index + 1]
            index += 1
        elif item == "--bump" and index + 1 < len(argv):
            args.bump = argv[index + 1]
            index += 1
        index += 1
    if args.selftest:
        return selftest()
    if args.bump:
        bump(args.bump)
        return 0
    minimum, tested = parse_compat(COMPAT.read_text(encoding="utf-8"))
    tag = fetch_latest_tag(args)
    report = build_report(tag, tested, minimum, load_releases(args))
    if args.json:
        print(json.dumps(report, ensure_ascii=False, indent=2))
    else:
        print(markdown(report))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
