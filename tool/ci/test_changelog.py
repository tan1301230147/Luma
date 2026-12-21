"""Exercise changelog collection and successive releases in a temporary Git repository."""
from contextlib import chdir
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import unittest

import changelog


def git(*args):
    return subprocess.check_output(["git", *args], encoding="utf-8", timeout=15).strip()


def commit(path, title):
    path = Path(path)
    path.parent.mkdir(exist_ok=True, parents=True)
    path.write_text(title, encoding="utf-8")
    git("add", "-A")
    git("commit", "-qm", title)
    return git("rev-parse", "HEAD")


class ChangelogTest(unittest.TestCase):
    def setUp(self):
        self.enterContext(chdir(self.enterContext(TemporaryDirectory())))
        git("init", "-q", "-b", "master")
        git("config", "user.name", "Local test")
        git("config", "user.email", "test@example.invalid")
        git("config", "commit.gpgsign", "false")
        git("config", "tag.gpgsign", "false")
        commit("README.md", "旧版提交")
        git("tag", "v2.0.0+105")
        changelog.FILE.write_text("# 版本记录\n\n## 未发布\n\n## v2.0.0+105\n\n- 上一版。\n", encoding="utf-8")
        git("add", "CHANGELOG.md")
        git("commit", "-qm", "归档 v2.0.0+105 版本记录")

    def test_curated_entries_and_missing_commits_are_included_once(self):
        changelog.add(["支持对话预览。", "支持对话预览。"])
        commit("lib/preview.dart", "内部实现细节")
        commit("lib/chat.dart", "fix(chat): 修正上翻时的跳动\n\n不对外展示的说明")
        sha = commit("core/src/lib.rs", "improve context selection")
        changelog.collect()
        changelog.collect()
        self.assertEqual(changelog.changes().splitlines(), [
            "- 支持对话预览。", "- 修正上翻时的跳动", f"- 更新本机核心（提交 {sha[:10]}）。"])

    def test_next_build_of_same_version_starts_with_empty_list(self):
        commit("lib/chat.dart", "支持预览")
        git("tag", "v2.0.0+106")
        changelog.collect()
        published = changelog.archive("v2.0.0+106")
        changelog.FILE.write_text(published, encoding="utf-8")
        git("commit", "-qam", "自动归档")
        commit("lib/chat.dart", "修正字号")
        changelog.collect()
        self.assertEqual(changelog.changes(), "- 修正字号")
        archived = changelog.archive("v2.0.0+107")
        self.assertIn("## v2.0.0+107\n\n- 修正字号\n\n## v2.0.0+106\n\n- 支持预览", archived)
        with self.assertRaisesRegex(ValueError, "归档"):
            changelog.archive("v2.0.0+106")

    def test_invalid_entry_never_replaces_existing_history(self):
        before = changelog.FILE.read_bytes()
        for message in ("", "中文\n## v2.0.0+119", "English only"):
            with self.assertRaises(ValueError):
                changelog.add(["第一条调整", message])
            self.assertEqual(changelog.FILE.read_bytes(), before)
