"""Validate tracked documentation and require positive evidence for each CI check."""

import json
import os
from pathlib import Path
import re
import subprocess
import sys
from urllib.parse import unquote, urlsplit


# Keep this independent of impact.py so a reduced plan can never authorize a release.
REQUIRED = {"docs", "ci", "rust", "flutter"}


def check_docs():
    tracked = subprocess.check_output(
        ["git", "ls-files", "-z", "--", "*.md"], timeout=30,
    ).decode("utf-8").split("\0")
    root = Path.cwd()
    errors = []
    for name in tracked:
        path = Path(name)
        if path.name not in ("Sideloadly.md", "README.md", "AGENTS.md", "CHANGELOG.md") and not name.startswith("docs/"):
            continue
        text = path.read_text(encoding="utf-8")
        print(f"Checking {name}")
        links = re.findall(r"\]\(([^)\s]+)\)", text)
        links.extend(re.findall(r"""<img\b[^>]*?\bsrc\s*=\s*["']([^"']+)["']""", text, re.I))
        for link in links:
            url = urlsplit(link)
            if url.scheme or url.netloc or not url.path:
                continue
            target = (path.parent / unquote(url.path)).resolve()
            if not target.is_relative_to(root) or not target.exists():
                errors.append(f"{name} -> {link}")
    if errors:
        raise SystemExit("Broken local links:\n" + "\n".join(errors))
    if "CHANGELOG.md" in tracked:
        import changelog
        import downloads
        changelog.read()
        downloads.sync(check=True)


def check_gate(needs):
    plan, checks = needs["plan"], needs["checks"]
    if plan["result"] != "success":
        raise ValueError(f"plan={plan['result']}")

    release = plan["outputs"]["release"]
    matrix = json.loads(plan["outputs"]["matrix"])
    jobs = [entry["job"] for entry in matrix["include"]]
    if not jobs or len(jobs) != len(set(jobs)) or not set(jobs) <= REQUIRED:
        raise ValueError("Invalid check matrix")
    if release not in ("true", "false") or (release == "true" and set(jobs) != REQUIRED):
        raise ValueError("Release requires a complete regression plan")

    results = checks["outputs"]
    failed = [job for job in jobs if results.get(job) != "success"]
    if failed:
        raise ValueError("Missing or unsuccessful checks: " + ", ".join(failed))
    if checks["result"] != "success":
        raise ValueError(f"checks={checks['result']}")
    return release == "true"


def record_gate():
    needs = json.loads(os.environ["NEEDS"])
    with Path(os.environ["GITHUB_STEP_SUMMARY"]).open("a", encoding="utf-8") as summary:
        print("## 检查结果\n", file=summary)
        for job, status in sorted(needs["checks"]["outputs"].items()):
            print(f"- {job} · {status}", file=summary)
        try:
            release = check_gate(needs)
        except (ValueError, KeyError, TypeError) as error:
            print(f"\n阻止打包和发布 · {error}", file=summary)
            raise
        print("\n" + ("全量通过，进入打包。" if release else "计划检查已通过，无需打包。"), file=summary)
    with Path(os.environ["GITHUB_OUTPUT"]).open("a", encoding="utf-8") as output:
        print("release=" + str(release).lower(), file=output)


if __name__ == "__main__":
    {"docs": check_docs, "gate": record_gate}[sys.argv[1]]()
