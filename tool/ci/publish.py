"""Publish only a complete, verified build of this commit."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
from urllib.parse import quote

PLATFORMS = {
    "Android": [("APK · ARMv8", "arm64-v8a.apk"), ("APK · ARMv7", "armeabi-v7a.apk"), ("APK · x64", "x86_64.apk")],
    "Windows": [(f"{label} · {arch}", f"{arch}-{ext}") for arch in ("x64", "arm64")
                for label, ext in (("Setup", "setup.exe"), ("Portable", "portable.zip"))],
    "macOS": [("DMG · Apple Silicon", "arm64.dmg"), ("DMG · Intel", "x64.dmg")],
    "Linux": [(f"{ext} · {arch}", f"{arch}.{ext}") for arch in ("x64", "arm64")
              for ext in ("AppImage", "deb", "rpm")],
}


def gh(*args):
    return subprocess.check_output(["gh", *args], text=True).strip()


def main():
    repo = os.environ["GITHUB_REPOSITORY"]
    commit = os.environ["GITHUB_SHA"]
    version = re.search(r"^version: (\d+\.\d+\.\d+)\+", Path("pubspec.yaml").read_text(), re.M)[1]
    number = 100 + int(os.environ["GITHUB_RUN_NUMBER"])
    tag = f"v{version}+{number}"
    dist = Path("dist")
    base = f"https://github.com/{repo}/releases/download/{quote(tag)}/"
    lines = [f"## Luma {version} · Build {number}", "",
             "**升级提示**　本版统一使用明文 JSON，不迁移旧版加密配置、对话和用量。请先保留重要资料。切勿分享含 API Key 的配置文件。", "",
             "| 系统 | 下载 |", "| --- | --- |"]
    expected = {}
    for platform, files in PLATFORMS.items():
        links = []
        for label, suffix in files:
            name = f"Luma-{platform}-{suffix}"
            expected[name] = dist / name
            links.append(f"[{label}]({base}{name})")
        lines.append(f"| {platform} | " + " · ".join(links) + " |")
    if len(expected) != 15 or set(dist.iterdir()) != set(expected.values()):
        raise RuntimeError(f"Unexpected assets: {set(dist.iterdir()) ^ set(expected.values())}")
    sums = []
    for name, path in sorted(expected.items()):
        if not path.is_file() or path.stat().st_size < 1_000_000:
            raise RuntimeError(f"Missing or incomplete package: {name}")
        with path.open("rb") as stream:
            digest = hashlib.file_digest(stream, "sha256").hexdigest()
        sums.append(f"{digest}  {name}")
    checks = dist / "SHA256SUMS.txt"
    checks.write_text("\n".join(sums) + "\n")
    lines.extend(["", f"[SHA-256 校验清单]({base}SHA256SUMS.txt)", "",
                  "Android 使用项目发布签名。Windows 未做代码签名，macOS 使用临时签名，未做 Apple 公证。桌面版为首次发布，建议先在测试环境试用。",
                  "", f"源代码提交 [{commit[:10]}](https://github.com/{repo}/commit/{commit})"])
    Path("notes.md").write_text("\n".join(lines), encoding="utf-8")
    releases = json.loads(gh("api", f"repos/{repo}/releases?per_page=100"))
    previous = next((r for r in releases if r["tag_name"] == tag), None)
    if previous:
        if previous["target_commitish"] != commit:
            raise RuntimeError("Tag already points to another commit")
        if not previous["draft"]:
            print(previous["html_url"])
            return
    else:
        gh("release", "create", tag, "--target", commit, "--draft",
           "--title", f"Luma {version} · Build {number}", "--notes-file", "notes.md")
    gh("release", "upload", tag, *map(str, expected.values()), str(checks), "--clobber")
    uploaded = json.loads(gh("release", "view", tag, "--json", "assets"))["assets"]
    if {a["name"]: a["size"] for a in uploaded} != {p.name: p.stat().st_size for p in dist.iterdir()}:
        raise RuntimeError("Remote asset verification failed")
    latest = gh("api", f"repos/{repo}/commits/master", "--jq", ".sha") == commit
    print(gh("release", "edit", tag, "--draft=false", "--latest=" + str(latest).lower()))


if __name__ == "__main__":
    main()

