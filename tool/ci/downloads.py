"""Keep README and release badges in sync with the package manifest."""
from pathlib import Path
from urllib.parse import quote

from impact import REPOSITORY

DIRECTORY = Path("screenshots/download")
# Package suffix, format, CPU and background colour. Order is also the download order.
PLATFORMS = {
    "Android": [
        ("arm64-v8a.apk", "APK", "ARMv8", "#147749"),
        ("armeabi-v7a.apk", "APK", "ARMv7", "#218550"),
        ("x86_64.apk", "APK", "x64", "#267963"),
    ],
    "Windows": [(f"{arch}-{ext}", label, cpu, color)
                for arch, cpu in (("x64", "x64"), ("arm64", "ARM64"))
                for ext, label, color in (("setup.exe", "安装版", "#126aa5"),
                                          ("portable.zip", "便携版", "#087d90"))],
    "macOS": [("arm64.dmg", "DMG", "Apple 芯片", "#20242b"), ("x64.dmg", "DMG", "Intel x64", "#176ba0")],
    "Linux": [(f"{arch}.{ext}", label, cpu, color)
              for arch, cpu in (("x64", "x64"), ("arm64", "ARM64"))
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
    split = {"Android": 56, "Windows": 68, "macOS": 60, "Linux": 90}[system]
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


def table(repo=REPOSITORY, tag=None, commit=None):
    release = "download/" + quote(tag, safe="") if tag else "latest/download"
    base = f"https://github.com/{repo}/releases/{release}/"
    images = f"https://raw.githubusercontent.com/{repo}/{commit}/" if commit else ""
    rows = {system: [] for system in PLATFORMS}
    for name, system, label, cpu, _ in packages():
        image = f"{images}{DIRECTORY.as_posix()}/{name}.svg"
        rows[system].append(f"[![{system} {label} · {cpu}]({image})]({base}{name})")
    lines = ["| 平台 | 下载 |", "| --- | --- |"]
    lines.extend(f"| {system} | {'<br>'.join(links)} |" for system, links in rows.items())
    return "\n".join(lines)


def sync(*, check):
    readme = Path("README.md")
    text = readme.read_text(encoding="utf-8")
    start = text.index("| 平台 |", text.index("## 下载\n"))
    end = text.index("\n\n", start)
    files = {readme: text[:start] + table() + text[end:]}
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
    sync(check=False)
