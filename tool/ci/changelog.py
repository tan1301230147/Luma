"""Maintain the Chinese pending list and archive it under the actual release tag."""
import argparse
from pathlib import Path
import re
import subprocess

FILE = Path("CHANGELOG.md")
HEADER = "# 版本记录\n\n## 未发布\n\n"
TAG = r"v[0-9]+\.[0-9]+\.[0-9]+\+[0-9]+"


SECTIONS = {"feat": "功能", "fix": "错误修复", "perf": "性能", "internal": "内部调整"}
NOTICE = "**升级提示** "
SCOPE = r"[\w.+ -]+"


def read():
    text = FILE.read_text(encoding="utf-8")
    if not text.startswith(HEADER) or text.count("## 未发布") != 1:
        raise ValueError("CHANGELOG.md 需要唯一的「未发布」段落")
    body = text[len(HEADER):]
    first = re.search(r"^## ", body, re.M)
    if not first:
        raise ValueError("CHANGELOG.md 缺少历史版本")
    pending, history = body[:first.start()], body[first.start():]
    headings = re.findall(r"^## (.*)$", history, re.M)
    if not headings or len(set(headings)) != len(headings) or not all(re.fullmatch(TAG, h) for h in headings):
        raise ValueError("CHANGELOG.md 的历史版本需要唯一的发布标签")
    groups = {kind: [] for kind in (*SECTIONS, "notice")}
    titles = {"### " + title: kind for kind, title in SECTIONS.items()}
    current = None
    for line in pending.splitlines():
        line = line.strip()
        if not line:
            continue
        if line in titles:
            current = titles[line]
        elif line.startswith(NOTICE) and not groups["notice"]:
            groups["notice"].append(line)
            current = None
        elif current and re.fullmatch(rf"- \*\*{SCOPE}\*\* .+", line):
            groups[current].append(line)
        else:
            raise ValueError(f"CHANGELOG.md 更新需按分类填写「- **模块** 说明」或一条升级提示：{line}")
    return groups, history


def render(groups, *, public=False):
    blocks = [f"### {title}\n\n" + "\n".join(groups[kind])
              for kind, title in SECTIONS.items() if groups[kind] and not (public and kind == "internal")]
    return "\n\n".join(blocks + groups["notice"])


def changes():
    groups, _ = read()
    return render(groups, public=True)


def archive(tag):
    groups, history = read()
    if not re.fullmatch(TAG, tag) or f"## {tag}" in history.splitlines():
        raise ValueError(f"CHANGELOG.md 无法归档到 {tag}")
    body = render(groups)
    if not body:
        raise ValueError("CHANGELOG.md 缺少本次更新内容")
    return f"{HEADER}## {tag}\n\n{body}\n\n{history}"


def append(groups, kind, scope, message):
    message = message.strip()
    if len(message.splitlines()) != 1 or "## " in message or not re.search("[一-鿿]", message):
        raise ValueError("请用一行中文概括每项调整")
    if kind == "notice":
        line = NOTICE + message
        if groups[kind] and line not in groups[kind]:
            raise ValueError("请合并为一条升级提示")
    else:
        if not scope.strip() or not re.fullmatch(SCOPE, scope):
            raise ValueError("请填写简短的模块名称")
        line = f"- **{scope.strip()}** {message}"
    if line not in groups[kind]:
        groups[kind].append(line)


def save(groups, history):
    body = render(groups)
    FILE.write_text(HEADER + (body + "\n\n" if body else "") + history, encoding="utf-8", newline="\n")


def add(messages, kind="feat", scope="应用"):
    groups, history = read()
    for message in messages:
        append(groups, kind, scope, message)
    save(groups, history)


def collect():
    # The newest archived tag is the last consumed commit, even for another build
    # of the same pubspec version. Ignore merges and commits with curated notes.
    groups, history = read()
    tag = history.splitlines()[0].removeprefix("## ")
    base = "refs/tags/" + tag
    subprocess.run(["git", "merge-base", "--is-ancestor", base, "HEAD"], check=True, timeout=30)
    log = subprocess.check_output([
        "git", "log", "--no-merges", "--reverse", "--format=%x00%H%n%s", "--name-only",
        f"{base}..HEAD", "--",
    ], encoding="utf-8", timeout=60)
    for record in log.split("\0")[1:]:
        sha, title, *paths = record.split("\n")
        paths = [path for path in paths if path]
        if not paths or FILE.name in paths:
            continue
        prefix = re.match(r"^([a-z]+)(?:\(([^)]+)\))?!?[:：]\s*", title)
        kind = prefix[1] if prefix else None
        scope = prefix[2] if prefix else None
        if prefix:
            title = title[prefix.end():].strip()
        user_change = any(path.startswith(("lib/", "core/", "android/", "windows/", "linux/", "macos/", "ios/"))
                          for path in paths)
        if not user_change or kind not in ("feat", "fix", "perf"):
            kind = "internal"
        if not re.search("[一-鿿]", title):
            kind, title = "internal", f"更新项目文件（提交 {sha[:10]}）。"
        # Treat the subject as plain text. Never copy commit bodies or author details.
        title = re.sub(r"([\\\x60*_{}\[\]<>()#|!~@])", r"\\\1", title)
        if not scope or not re.fullmatch(SCOPE, scope) or not scope.strip():
            scope = "工程" if kind == "internal" else "应用"
        append(groups, kind, scope, title)
    save(groups, history)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(required=True, dest="command")
    entry = commands.add_parser("add")
    entry.add_argument("--type", choices=(*SECTIONS, "notice"), default="feat")
    entry.add_argument("--scope", default="应用")
    entry.add_argument("messages", nargs="+")
    commands.add_parser("collect")
    args = parser.parse_args()
    if args.command == "add":
        add(args.messages, args.type, args.scope)
    else:
        collect()
