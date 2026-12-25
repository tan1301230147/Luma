"""Name build artifacts and render the matching GitHub Release download table."""
import argparse
import os
from pathlib import Path
import re
from urllib.parse import quote


CHECKS = "SHA256SUMS.txt"
DIRECTORY = Path("screenshots/download")
# Package suffix, format, CPU and background colour. Order is also the download order.
PLATFORMS = {
    "Android": [
        ("arm64-v8a.apk", "APK", "ARMv8", "#147749"),
        ("armeabi-v7a.apk", "APK", "ARMv7", "#218550"),
    ],
    "Windows": [(f"{arch}-{ext}", label, cpu, color)
                for arch, cpu in (("x64", "x64"), ("arm64", "ARM64"))
                for ext, label, color in (("setup.exe", "安装版", "#126aa5"),
                                          ("portable.zip", "便携版", "#087d90"))],
    "macOS": [("x64.dmg", "DMG", "Intel x64", "#176ba0")],
    "iOS": [("arm64-unsigned.ipa", "IPA", "ARM64", "#246698")],
    "Linux": [(f"{arch}.{ext}", label, cpu, color)
              for arch, cpu in (("x64", "x64"),)
              for ext, label, color in (("AppImage", "AppImage", "#c04421"),
                                        ("deb", "DEB", "#b24e16"), ("rpm", "RPM", "#93600a"))],
}

# Small original pictograms, drawn on a 16 px grid.
ICONS = {
    "Android": (
        '<path fill="#71edaf" d="M1 11a7 7 0 0 1 14 0z"/>'
        '<path stroke="#71edaf" stroke-linecap="round" d="m3 2 2 3m8-3-2 3"/>'
        '<g fill="#37424d"><circle cx="5" cy="8" r=".9"/><circle cx="11" cy="8" r=".9"/></g>'
    ),
    "iOS": '<rect x="3" width="10" height="16" rx="2"/><path stroke="#414b56" d="M6 14h4M6 2h4"/>',
    "Windows": '<path fill="#90d9ff" d="M2 2h5.5v5.5H2zm6.5 0H14v5.5H8.5zM2 8.5h5.5V14H2zm6.5 0H14V14H8.5z"/>',
    "macOS": (
        '<path d="M8 4Q8 1 11.5.5Q11 4 8 4M13.6 5.8Q10.8 2.9 8 5C3 2.6.3 8.1 4.3 13.6'
        'C6 16 6.4 14.3 8.3 14.3S11.4 17 14 11Q10.2 8.7 13.6 5.8"/>'
    ),
    "Linux": (
        '<path fill="#ffcf63" d="M1 14Q1 12 5 11L6 15zM15 14Q15 12 11 11L10 15z"/>'
        '<path d="M4 11C4 8 6 8 6 5Q8-1 10 5C10 8 12 8 12 11Q8 15 4 11"/>'
        '<path fill="#ffbd41" d="M5.7 5 8 4l2.3 1L8 6.6z"/>'
    ),
}


def packages():
    for system, variants in PLATFORMS.items():
        for suffix, label, cpu, color in variants:
            yield f"Luma-{system}-{suffix}", system, label, cpu, color


def badge(system, label, cpu, color):
    split = {"iOS": 56, "Android": 56, "Windows": 68, "macOS": 60, "Linux": 90}[system]
    width = split + (84 if system == "macOS" else 60)
    return f"""<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="24" viewBox="0 0 {width} 24" role="img" aria-label="{system} {label} {cpu}">
  <title>{system} {label} · {cpu}</title>
  <rect y="1" width="{width}" height="22" rx="4" fill="{color}"/>
  <path fill="#414b56" d="M4 1H{split}v22H4a4 4 0 0 1-4-4V5a4 4 0 0 1 4-4z"/>
  <g fill="white" transform="translate(5 4)">{ICONS[system]}</g>
  <g fill="white" text-anchor="middle" font-family="Verdana,Arial,Microsoft YaHei,sans-serif" font-size="11" font-weight="bold">
    <text x="{(split + 20) // 2}" y="16">{label}</text>
    <text x="{(width + split) // 2}" y="16">{cpu}</text>
  </g>
</svg>
"""


def release_version():
    pubspec = Path("pubspec.yaml").read_text(encoding="utf-8")
    versions = re.findall(r"^version: +([0-9]+\.[0-9]+\.[0-9]+)\+[0-9]+ *$", pubspec, re.M)
    if len(versions) != 1:
        raise RuntimeError("Expected one version: major.minor.patch+build in pubspec.yaml")
    version = versions[0]
    number = 100 + int(os.environ["GITHUB_RUN_NUMBER"])
    return version, number


def asset_name(name, tag):
    # Keep the tag's build number without a literal plus in the download filename.
    return name.replace("Luma-", f"Luma-{tag.replace('+', '-build')}-", 1)


def version_packages(dist):
    version, number = release_version()
    tag = f"v{version}+{number}"
    known = {name for name, *_ in packages()}
    paths = list(dist.iterdir())
    if not paths or any(path.name not in known or not path.is_file() for path in paths):
        raise RuntimeError(f"Unexpected package output: {paths}")
    for path in paths:
        path.rename(path.with_name(asset_name(path.name, tag)))


def table(repo, tag, commit):
    base = f"https://github.com/{repo}/releases/download/{quote(tag, safe='')}/"
    images = f"https://raw.githubusercontent.com/{repo}/{commit}/"
    rows = {system: [] for system in PLATFORMS}
    for name, system, label, cpu, _ in packages():
        image = f"{images}{DIRECTORY.as_posix()}/{name}.svg"
        rows[system].append(f"[![{system} {cpu} {label}]({image})]({base}{asset_name(name, tag)})")
    rows["iOS"][0] += f" 未签名 · [自签名教程](https://github.com/{repo}/blob/{commit}/Sideloadly.md)"
    lines = ["| 平台 | 安装包 |", "| --- | --- |"]
    lines.extend(f"| {system} | {' '.join(links)} |" for system, links in rows.items())
    lines.append(f"| 源码 | [Luma 与构建脚本](https://github.com/{repo}/archive/{commit}.zip) · "
                 "[AIMux 0.8.1](https://github.com/arcships/aimux/archive/edbc075bcf88dd0fed25d0784368961c33c054ce.zip) · "
                 "[Prism UI 0.2.0](https://pub.dev/api/archives/prism_ui-0.2.0.tar.gz) |")
    lines.append(f"| 文件校验 | [SHA-256]({base}{CHECKS}) |")
    return "\n".join(lines)


def sync(*, check):
    files = {}
    for name, *detail in packages():
        files[DIRECTORY / f"{name}.svg"] = badge(*detail)
    for path, expected in files.items():
        if path.is_file() and path.read_text(encoding="utf-8") == expected:
            continue
        if check:
            raise ValueError(f"{path} 与下载清单不一致，请运行 python tool/ci/downloads.py")
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(expected, encoding="utf-8", newline="\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version-dist", type=Path, help="Add the release version to this job's packages")
    args = parser.parse_args()
    if args.version_dist:
        version_packages(args.version_dist)
    else:
        sync(check=False)
