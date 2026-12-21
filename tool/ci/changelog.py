"""Maintain the Chinese pending list and archive it under the actual release tag."""
import argparse
from pathlib import Path
import re
import subprocess

FILE = Path("CHANGELOG.md")
HEADER = "# 版本记录\n\n## 未发布\n\n"
TAG = r"v[0-9]+\.[0-9]+\.[0-9]+\+[0-9]+"


def read():
    text = FILE.read_text(encoding="utf-8")
    if not text.startswith(HEADER) or text.count("## 未发布") != 1:
        raise ValueError("CHANGELOG.md 需要唯一的「未发布」段落")
    pending, marker, rest = text[len(HEADER):].partition("## ")
    history = marker + rest
    headings = re.findall(r"^## (.*)$", history, re.M)
    if not headings or len(set(headings)) != len(headings) or not all(re.fullmatch(TAG, h) for h in headings):
        raise ValueError("CHANGELOG.md 的历史版本需要唯一的发布标签")
    items = [line.strip() for line in pending.splitlines() if line.strip()]
    if any(not line.startswith("- ") for line in items):
        raise ValueError("CHANGELOG.md 的每条更新需单独一行，以「- 」开头")
    return items, history


def changes():
    items, _ = read()
    if not items:
        raise ValueError("CHANGELOG.md 缺少本次更新内容")
    return "\n".join(items)


def archive(tag):
    _, history = read()
    if not re.fullmatch(TAG, tag) or f"## {tag}\n" in history:
        raise ValueError(f"CHANGELOG.md 无法归档到 {tag}")
    return f"{HEADER}## {tag}\n\n{changes()}\n\n{history}"


def add(messages):
    items, history = read()
    for message in messages:
        message = message.strip()
        if len(message.splitlines()) != 1 or "## " in message or not re.search("[一-鿿]", message):
            raise ValueError("请用一行中文概括每项调整")
        line = "- " + message
        if line not in items:
            items.append(line)
    body = "\n".join(items) + "\n\n" if items else ""
    FILE.write_text(HEADER + body + history, encoding="utf-8", newline="\n")


def collect():
    # The newest archived tag is the last consumed commit, even for another build
    # of the same pubspec version. Ignore merges and commits with curated notes.
    _, history = read()
    tag = history.splitlines()[0].removeprefix("## ")
    base = "refs/tags/" + tag
    subprocess.run(["git", "merge-base", "--is-ancestor", base, "HEAD"], check=True, timeout=30)
    log = subprocess.check_output([
        "git", "log", "--no-merges", "--reverse", "--format=%x00%H%n%s", "--name-only",
        f"{base}..HEAD", "--",
    ], encoding="utf-8", timeout=60)
    messages = []
    for record in log.split("\0")[1:]:
        sha, title, *paths = record.split("\n")
        paths = [path for path in paths if path]
        if not paths or FILE.name in paths:
            continue
        title = re.sub(r"^[a-z]+(?:\([^)]+\))?!?[:：]\s*", "", title).strip()
        if re.search("[一-鿿]", title):
            # Treat the subject as plain text. Never copy commit bodies or author details.
            title = re.sub(r"([\\\x60*_{}\[\]<>()#|!~@])", r"\\\1", title)
            messages.append(title)
        else:
            areas = {"lib/": "应用功能", "core/": "本机核心", "test/": "测试用例",
                     "tool/": "工程脚本", ".github/": "构建流程", "README.md": "项目介绍",
                     "android/": "Android 端", "windows/": "Windows 端", "linux/": "Linux 端",
                     "macos/": "macOS 端"}
            names = [label for key, label in areas.items() if any(path.startswith(key) for path in paths)]
            messages.append(f"更新{'、'.join(names) or '项目文件'}（提交 {sha[:10]}）。")
    add(messages)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(required=True, dest="command")
    commands.add_parser("add").add_argument("messages", nargs="+")
    commands.add_parser("collect")
    args = parser.parse_args()
    if args.command == "add":
        add(args.messages)
    else:
        collect()
