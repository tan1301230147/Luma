"""Select required checks for GitHub Actions before building any packages."""
from fnmatch import fnmatchcase
import json
import os
from pathlib import Path
import re
import subprocess


REPOSITORY = "tan1301230147/Luma"
JOBS = ("docs", "ci", "rust", "flutter")

# First match per path, union across both sides of the diff. Native changes
# also run the Flutter suite, which loads the Rust library through FFI.
RULES = (
    (("docs/*", "screenshots/*.png", "screenshots/*.gif", "screenshots/download/*.svg",
      "Sideloadly.md", "README.md", "CHANGELOG.md", "AGENTS.md", "*/AGENTS.md", "*/README.md"), ("docs",)),
    (("tool/ci/aimux.sh", "tool/ci/aimux.lock", "tool/ci/verify_aimux.dart"), ("ci", "flutter")),
    (("tool/ci/*", ".github/workflows/*", "tool/*.ps1", "scripts/*.ps1"), ("ci",)),
    (("core/*", "lib/native_core.dart"), ("rust", "flutter")),
    (("ios/*", "android/*", "windows/*", "macos/*", "linux/*"), ("ci", "flutter")),
    (("lib/*", "test/*", "assets/*", "vendor/aimux/*", "analysis_options.yaml",
      "pubspec.yaml", "pubspec.lock", "config.example.json"), ("flutter",)),
)


def required_jobs(path):
    for patterns, jobs in RULES:
        if any(fnmatchcase(path, pattern) for pattern in patterns):
            return jobs
    return JOBS


def last_release_ref():
    # Failed builds and unpublished drafts must not move the comparison base.
    releases = json.loads(subprocess.check_output([
        "gh", "release", "list", "--repo", REPOSITORY, "--exclude-drafts",
        "--limit", "1", "--json", "tagName",
    ], text=True, timeout=60))
    if releases == []:
        return None
    tag = releases[0]["tagName"]
    ref = "refs/tags/" + tag
    subprocess.run(["git", "check-ref-format", ref], check=True, timeout=15)
    return ref


def base_commit(event, payload, official):
    if official:
        ref = last_release_ref()
    elif event == "push":
        ref = payload.get("before")
    elif event == "pull_request":
        # actions/checkout tests the synthetic PR merge against this base.
        ref = payload["pull_request"]["base"]["sha"]
    else:
        return None
    if not ref or ref == "0" * 40:
        return None
    if not official and not re.fullmatch("[0-9a-f]{40}", ref):
        raise ValueError("Invalid event base SHA")
    result = subprocess.run(
        ["git", "rev-parse", "--quiet", "--verify", ref + "^{commit}"],
        capture_output=True, text=True, timeout=15,
    )
    if result.returncode == 1:
        return None
    result.check_returncode()
    return result.stdout.strip()


def plan():
    event = os.environ["GITHUB_EVENT_NAME"]
    payload = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text(encoding="utf-8"))
    official = (
        os.environ["GITHUB_REPOSITORY"] == REPOSITORY
        and os.environ["GITHUB_REF"] == "refs/heads/master"
        and event in ("push", "workflow_dispatch")
        and not payload.get("deleted")
    )
    head = os.environ["GITHUB_SHA"]
    if subprocess.check_output(["git", "rev-parse", "HEAD"], text=True, timeout=15).strip() != head:
        raise RuntimeError("Checkout does not match the event commit")
    base = base_commit(event, payload, official)
    source = "上次正式发布" if official else "事件基准"
    if not base:
        return JOBS, official, source + "不可用，执行全量检查。"
    # Treat renames as deletions plus additions. NUL handles newlines in filenames.
    changed = subprocess.check_output(
        ["git", "diff", "--name-only", "-z", "--no-renames", base, head, "--"], timeout=60,
    )
    paths = changed.decode("utf-8", "surrogateescape").split("\0")[:-1]
    groups = {required_jobs(path) for path in paths}
    selected = set().union(*groups)
    reason = f"{source} `{base[:10]}..{head[:10]}` 共 {len(paths)} 条路径。"
    if not selected or selected == {"docs"}:
        return ("docs",), False, reason + "无代码变化，仅检查文档。"
    if official:
        return JOBS, True, reason + "正式发布前执行全量检查。"
    if JOBS in groups:
        return JOBS, False, reason + "包含未识别路径，执行全量检查。"
    return selected, False, reason + "执行各变更路径匹配的检查。"


def main():
    selected, release, reason = plan()
    if not selected or not set(selected).issubset(JOBS):
        raise ValueError("Invalid impact plan")
    matrix = {"include": [{"job": job} for job in JOBS if job in selected]}
    with Path(os.environ["GITHUB_OUTPUT"]).open("a", encoding="utf-8") as output:
        print("matrix=" + json.dumps(matrix, separators=(",", ":")), file=output)
        print("release=" + str(release).lower(), file=output)
    with Path(os.environ["GITHUB_STEP_SUMMARY"]).open("a", encoding="utf-8") as summary:
        print(f"## 影响分析\n\n{reason}\n", file=summary)
        for job in JOBS:
            status = "执行" if job in selected else "跳过，未涉及该模块"
            print(f"- `{job}` {status}", file=summary)
        if release:
            action = "所有检查通过后执行"
        elif set(selected) == {"docs"}:
            action = "跳过，无待发布代码变更"
        else:
            action = "跳过，仅正式仓库 master 的推送或手动运行可发布"
        print("- 构建发布 " + action, file=summary)


if __name__ == "__main__":
    main()
