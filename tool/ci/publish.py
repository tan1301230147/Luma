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

CHECKS = "SHA256SUMS.txt"
MIN_PACKAGE_SIZE = 1_000_000


def api(path, *args):
    result = subprocess.check_output(["gh", "api", path, *args], encoding="utf-8", timeout=240)
    return json.loads(result) if result.strip() else None


def check_tag(repo, tag, commit, required=False):
    # GitHub ignores target_commitish if the tag already exists.
    for ref in api(f"repos/{repo}/git/matching-refs/tags/{quote(tag)}"):
        if ref["ref"] == f"refs/tags/{tag}":
            obj = ref["object"]
            if obj["type"] == "tag":
                obj = api(f"repos/{repo}/git/tags/{obj['sha']}")["object"]
            if obj["type"] != "commit" or obj["sha"] != commit:
                raise RuntimeError(f"Tag {tag} does not point to {commit}")
            return
    if required:
        raise RuntimeError(f"Missing tag: {tag}")


def release_notes(repo, tag, commit, title, version):
    base = f"https://github.com/{repo}/releases/download/{quote(tag)}/"
    lines = [f"## {title}", ""]
    if version == "2.0.0":
        lines.extend([
            "- Android 和桌面端统一使用 AIMux。新增 Claude Messages 和 Gemini API，可按模型能力发送图片和文件附件。",
            "- 重新生成时保留旧回答，可切换版本、从历史问题创建分支或导出 Markdown。",
            "- 支持临时对话、助手预设、技能和远程 MCP 工具。长文可按目录跳读，选中内容继续追问。",
            "- 修复缓存命中量分批返回时可能高估费用的问题。统计按新增输入、缓存命中、输出和总额展示，实报总额优先。",
            "",
        ])
    elif version == "1.4.0":
        lines.extend([
            "- 在供应商页面管理模型，按模型选择推理档位。Astra 新增持续推理模式。",
            "- 新增 API 联网工具开关，实际可用性取决于所选供应商和模型。",
            "- 桌面端采用竖屏窗口布局。侧边栏可前往 GitHub 点 Star，关于页面可查看版本或反馈问题。",
            "",
        ])
    if version.startswith("2."):
        lines.extend([
            "**从 1.x 升级前请先备份重要资料。** Luma 2 使用独立的 `v2` 数据目录，保留旧文件，不迁移历史会话。",
            "请重新导入配置或手动设置供应商。导入前核对供应商地址、API Key 等敏感字段，勿分享明文配置。",
        ])
    else:
        lines.append("**升级提示**　1.3.0 起使用明文 JSON，不迁移 1.2.x 的加密数据。请先备份重要资料，勿分享含 API Key 的配置文件。")
    lines.extend(["", "| 系统 | 下载 |", "| --- | --- |"])
    for platform, files in PLATFORMS.items():
        links = [f"[{label}]({base}Luma-{platform}-{suffix})" for label, suffix in files]
        lines.append(f"| {platform} | " + " · ".join(links) + " |")
    lines.extend(["", f"[SHA-256 校验清单]({base}{CHECKS})", "",
                  "Android 使用项目发布签名。Windows 未做代码签名，macOS 使用临时签名，未做 Apple 公证。",
                  "", f"源代码提交 [{commit[:10]}](https://github.com/{repo}/commit/{commit})"])
    return "\n".join(lines)


def manifest(packages):
    return "".join(f"{digest}  {name}\n" for name, (_, digest) in sorted(packages.items())).encode()


def prepare_assets(dist):
    names = {f"Luma-{platform}-{suffix}" for platform, files in PLATFORMS.items() for _, suffix in files}
    actual = {path.name for path in dist.iterdir()} - {CHECKS}
    if len(names) != 15 or actual != names:
        raise RuntimeError(f"Unexpected assets: {actual ^ names}")
    packages = {}
    for name in sorted(names):
        path = dist / name
        if path.is_symlink() or not path.is_file() or path.stat().st_size < MIN_PACKAGE_SIZE:
            raise RuntimeError(f"Missing or incomplete package: {name}")
        with path.open("rb") as stream:
            packages[name] = path.stat().st_size, hashlib.file_digest(stream, "sha256").hexdigest()
    checks = dist / CHECKS
    data = manifest(packages)
    if checks.is_symlink() or (checks.exists() and checks.read_bytes() != data):
        raise RuntimeError(f"Invalid local {CHECKS}")
    checks.write_bytes(data)
    packages[CHECKS] = len(data), hashlib.sha256(data).hexdigest()
    return packages


def remote_files(release, expected):
    assets = release["assets"]
    by_name = {a["name"]: a for a in assets}
    if len(by_name) != len(assets) or by_name.keys() - expected.keys():
        raise RuntimeError("Duplicate or unexpected remote assets")
    return by_name


def metadata(asset):
    if asset["state"] == "uploaded" and re.fullmatch(r"sha256:[a-f0-9]{64}", asset.get("digest") or ""):
        return asset["size"], asset["digest"][7:]


def verify_assets(release, expected, already_public=False):
    files = remote_files(release, expected)
    if files.keys() != expected.keys():
        raise RuntimeError(f"Missing remote assets: {expected.keys() - files.keys()}")
    packages = {}
    for name, asset in files.items():
        if name == CHECKS:
            continue
        info = metadata(asset)
        if not info or info[0] < MIN_PACKAGE_SIZE or (not already_public and info != expected[name]):
            raise RuntimeError(f"Remote asset verification failed: {name}")
        packages[name] = info
    # Rebuilds can change timestamps. Verify the published set against its own manifest.
    data = manifest(packages)
    if metadata(files[CHECKS]) != (len(data), hashlib.sha256(data).hexdigest()):
        raise RuntimeError(f"Remote asset verification failed: {CHECKS}")


def validate_release(release, tag, commit, draft):
    if (release["tag_name"] != tag or release["target_commitish"] != commit
            or release["draft"] is not draft or release["prerelease"] is not False):
        raise RuntimeError(f"Release {tag} has a conflicting target or status")


def upload_draft(repo, release, expected, dist):
    # Address only this draft ID, never overwrite by tag. Resume incomplete uploads.
    files = remote_files(release, expected)
    endpoint = f"repos/{repo}/releases/{release['id']}"
    for name, info in expected.items():
        if name in files:
            if metadata(files[name]) == info:
                continue
            current = api(endpoint)
            validate_release(current, release["tag_name"], release["target_commitish"], True)
            api(f"repos/{repo}/releases/assets/{files[name]['id']}", "-X", "DELETE")
        api(f"https://uploads.github.com/{endpoint}/assets?name={quote(name)}",
            "-X", "POST", "-H", "Content-Type: application/octet-stream", "--input", str(dist / name))


def main():
    if (os.environ.get("GITHUB_REF") != "refs/heads/master"
            or os.environ.get("GITHUB_EVENT_NAME") not in {"push", "workflow_dispatch"}):
        raise RuntimeError("Only a push or manual run on master can publish")
    repo = os.environ["GITHUB_REPOSITORY"]
    commit = os.environ["GITHUB_SHA"]
    pubspec = Path("pubspec.yaml").read_text(encoding="utf-8")
    versions = re.findall(r"^version: +([0-9]+\.[0-9]+\.[0-9]+)\+[0-9]+ *$", pubspec, re.M)
    if len(versions) != 1:
        raise RuntimeError("Expected one version: major.minor.patch+build in pubspec.yaml")
    version = versions[0]
    number = 100 + int(os.environ["GITHUB_RUN_NUMBER"])
    tag = f"v{version}+{number}"
    title = f"Luma {version} · Build {number}"
    dist = Path("dist")
    expected = prepare_assets(dist)
    endpoint = f"repos/{repo}/releases"
    pages = api(f"{endpoint}?per_page=100", "--paginate", "--slurp")
    matches = [r for page in pages for r in page if r["tag_name"] == tag]
    if len(matches) > 1:
        raise RuntimeError(f"Multiple releases for {tag}")
    check_tag(repo, tag, commit, required=bool(matches and not matches[0]["draft"]))
    if matches:
        release = api(f"{endpoint}/{matches[0]['id']}")
        validate_release(release, tag, commit, matches[0]["draft"])
        if not release["draft"]:
            verify_assets(release, expected, already_public=True)
            print(release["html_url"])
            return
    else:
        notes = release_notes(repo, tag, commit, title, version)
        release = api(endpoint, "-X", "POST", "-F", "draft=true", "-f", f"tag_name={tag}",
                      "-f", f"target_commitish={commit}", "-f", f"name={title}", "-f", f"body={notes}")
    validate_release(release, tag, commit, True)
    upload_draft(repo, release, expected, dist)
    target = f"{endpoint}/{release['id']}"
    draft = api(target)
    validate_release(draft, tag, commit, True)
    verify_assets(draft, expected)
    check_tag(repo, tag, commit)
    latest = api(f"repos/{repo}/commits/master")["sha"] == commit
    result = api(target, "-X", "PATCH", "-F", "draft=false", "-f", f"make_latest={str(latest).lower()}")
    validate_release(result, tag, commit, False)
    check_tag(repo, tag, commit, required=True)
    verify_assets(result, expected)
    print(result["html_url"])


if __name__ == "__main__":
    main()
