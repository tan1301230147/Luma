"""Exercise publishing using only synthetic files and an in-memory GitHub API."""
from contextlib import chdir
from base64 import b64decode
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest
from urllib.parse import quote
from unittest.mock import patch

import downloads
import publish


REPO = "example/Luma"
SHA = "a" * 40
TAG = "v1.4.0+123"
CHECKS = "SHA256SUMS.txt"
APK = "Luma-v1.4.0-build123-Android-arm64-v8a.apk"
RELEASES = f"repos/{REPO}/releases"
BASE_NAMES = {
    "Luma-Android-arm64-v8a.apk", "Luma-Android-armeabi-v7a.apk",
    "Luma-macOS-x64.dmg",
    *(f"Luma-Windows-{arch}-{kind}" for arch in ("arm64", "x64") for kind in ("setup.exe", "portable.zip")),
    "Luma-iOS-arm64-unsigned.ipa",
    *(f"Luma-Linux-x64.{ext}" for ext in ("AppImage", "deb", "rpm")),
}
PACKAGES = {name.replace("Luma-", "Luma-v1.4.0-build123-") for name in BASE_NAMES}


class ReleaseNotesTest(unittest.TestCase):
    def setUp(self):
        self.enterContext(chdir(self.enterContext(tempfile.TemporaryDirectory())))
        Path("CHANGELOG.md").write_text(
            "# 版本记录\n\n## 未发布\n\n### 功能\n\n- **附件** Claude 和 Gemini 支持附件。\n\n## v2.0.0+121\n\n- 旧版。\n", encoding="utf-8")

    def test_release_matrix(self):
        root = Path(__file__).resolve().parents[2]
        workflow = (root / ".github/workflows/release.yml").read_text(encoding="utf-8")
        jobs = re.findall(r"platform: (\w+), arch: ([\w-]+)", workflow)
        self.assertCountEqual(jobs, [
            ("android", "arm64-v8a"), ("android", "armeabi-v7a"),
            ("ios", "arm64"), ("linux", "x64"),
            ("windows", "x64"), ("windows", "arm64"), ("macos", "x64"),
        ])
        self.assertEqual({name for name, *_ in downloads.packages()}, BASE_NAMES)

    def test_only_release_has_download_guidance(self):
        readme = Path(__file__).resolve().parents[2].joinpath("README.md").read_text(encoding="utf-8")
        self.assertNotRegex(readme, r"(?i)下载|download|/releases|SHA-256")
        notes = publish.release_notes(REPO, TAG, SHA)
        self.assertIn("| 平台 | 安装包 |", notes)
        self.assertIn("x64 安装版", notes)
        self.assertIn(f"https://github.com/{REPO}/blob/{SHA}/Sideloadly.md", notes)
        self.assertIn("未签名", notes)
        self.assertNotIn("Linux-arm64", notes)
        self.assertNotIn("macOS-arm64", notes)
        for system, count in (("Android", 2), ("Windows", 4), ("macOS", 1), ("Linux", 3), ("iOS", 1)):
            rows = [line for line in notes.splitlines() if line.startswith(f"| {system} |")]
            self.assertEqual(len(rows), 1)
            self.assertEqual(rows[0].count("[!["), count)
        for name in BASE_NAMES:
            image = f"https://raw.githubusercontent.com/{REPO}/{SHA}/screenshots/download/{name}.svg"
            asset = name.replace("Luma-", "Luma-v1.4.0-build123-")
            self.assertIn(f"]({image})](https://github.com/{REPO}/releases/download/{quote(TAG)}/{asset})", notes)

    def test_upgrade_notice_and_complete_downloads_for_v2(self):
        publish.changelog.add(["旧会话不迁移，请先备份。"], "notice")
        publish.changelog.add(["调整测试。"], "internal", "测试")
        publish.changelog.add(["减少重复排版。"], "perf", "渲染")
        publish.changelog.add(["修复跳动。"], "fix", "阅读")
        notes = publish.release_notes(REPO, "v2.0.0+123", SHA)
        self.assertEqual(re.findall(r"^### (.+)$", notes, re.M), ["功能", "错误修复", "性能", "安装"])
        self.assertIn("**升级提示** 旧会话不迁移，请先备份。", notes)
        self.assertNotRegex(notes, "调整测试|多数 Android|本次更新|API Key")
        self.assertIn("**附件** Claude 和 Gemini 支持附件。", notes)
        self.assertTrue(notes.splitlines()[-1].startswith("| 文件校验 | [SHA-256]"))
        self.assertIn(f"/archive/{SHA}.zip", notes)
        self.assertIn("AIMux", notes)
        self.assertIn("Prism UI", notes)
        self.assertNotIn("1.3.0", notes)
        urls = re.findall(r"/releases/download/v2\.0\.0%2B123/([^)]+)\)", notes)
        expected = {name.replace("1.4.0", "2.0.0") for name in PACKAGES}
        self.assertCountEqual(urls, expected | {CHECKS})


class PublishTest(unittest.TestCase):
    def setUp(self):
        self.enterContext(chdir(self.enterContext(tempfile.TemporaryDirectory())))
        self.enterContext(patch.object(os, "environ", {
            "GITHUB_REPOSITORY": REPO, "GITHUB_SHA": SHA, "GITHUB_RUN_NUMBER": "23",
            "GITHUB_REF": "refs/heads/master", "GITHUB_EVENT_NAME": "push",
        }))
        Path("pubspec.yaml").write_text("version: 1.4.0+101\n")
        Path("CHANGELOG.md").write_text(
            "# 版本记录\n\n## 未发布\n\n### 功能\n\n- **对话** 窄屏可以预览对话。\n\n## v1.4.0+122\n\n- 上次的功能。\n", encoding="utf-8")
        self.dist = Path("dist")
        self.dist.mkdir()
        for name in BASE_NAMES:
            (self.dist / name).write_bytes(name.encode().ljust(1_000_000, b"."))
        downloads.version_packages(self.dist)
        self.enterContext(patch.object(subprocess, "check_output", self.gh))
        self.enterContext(patch("builtins.print"))
        self.master = SHA
        self.tag_sha = None
        self.release = None
        self.writes = []
        self.corrupt = None
        self.interrupt = None
        self.latest = None
        self.before_verify = None
        self.archive = None
        self.block_archive = False

    def gh(self, command, **options):
        self.assertEqual(command[:2], ["gh", "api"])
        path, *args = command[2:]
        method = args[args.index("-X") + 1] if "-X" in args else "GET"
        if method != "GET":
            self.writes.append((method, path))
        if path == f"{RELEASES}?per_page=100":
            self.assertIn("--paginate", args)
            self.assertIn("--slurp", args)
            return json.dumps([[], [self.release]] if self.release else [[]])
        if path == f"repos/{REPO}/git/matching-refs/tags/{quote(TAG)}":
            return json.dumps([{"ref": f"refs/tags/{TAG}",
                                "object": {"type": "commit", "sha": self.tag_sha}}]
                              if self.tag_sha else [])
        if path == f"repos/{REPO}/commits/master":
            return json.dumps({"sha": self.master})
        if path == "graphql":
            self.assertFalse(self.release["draft"])
            self.assertEqual(self.tag_sha, SHA)
            self.assertEqual(len(self.release["assets"]), 12)
            body = json.loads(options["input"])
            data = body["variables"]["input"]
            self.assertEqual(data["branch"], {"repositoryNameWithOwner": REPO, "branchName": "master"})
            self.assertEqual(data["expectedHeadOid"], self.master)
            [file] = data["fileChanges"]["additions"]
            self.assertEqual(file["path"], "CHANGELOG.md")
            self.assertIn(TAG, data["message"]["headline"])
            self.writes.append(("COMMIT", path))
            if self.block_archive:
                raise subprocess.CalledProcessError(1, command)
            self.archive = b64decode(file["contents"]).decode()
            self.master = "d" * 40
            return json.dumps({"data": {"createCommitOnBranch": {"commit": {"oid": self.master}}}})
        if path == RELEASES and method == "POST":
            self.notes = next(arg[5:] for arg in args if arg.startswith("body="))
            self.title = next(arg[5:] for arg in args if arg.startswith("name="))
            self.assertIsNone(self.release)
            self.assertIn("draft=true", args)
            self.assertIn("prerelease=false", args)
            self.assertIn(f"tag_name={TAG}", args)
            self.assertIn(f"target_commitish={SHA}", args)
            self.release = {"id": 7, "tag_name": TAG, "target_commitish": SHA, "draft": True,
                            "prerelease": "prerelease=true" in args, "html_url": "public", "assets": []}
        elif path == f"{RELEASES}/7" and method == "PATCH":
            self.assertIn("draft=false", args)
            self.assertIn("prerelease=false", args)
            self.assertTrue(self.release["draft"])
            self.latest = next(arg.split("=")[1] for arg in args if arg.startswith("make_latest="))
            self.release["draft"] = False
            self.tag_sha = SHA
        elif path.startswith(f"https://uploads.github.com/{RELEASES}/7/assets?name="):
            self.assertTrue(self.release["draft"])
            self.assertEqual(method, "POST")
            local = Path(args[args.index("--input") + 1])
            self.assertEqual(path.split("=")[1], local.name)
            if self.interrupt and len(self.release["assets"]) == 3:
                raise self.interrupt
            data = local.read_bytes()
            digest = "0" * 64 if local.name == self.corrupt else hashlib.sha256(data).hexdigest()
            asset = {"name": local.name, "size": len(data), "state": "uploaded",
                     "digest": "sha256:" + digest, "id": len(self.writes)}
            self.release["assets"].append(asset)
            return json.dumps(asset)
        elif method == "DELETE" and path.startswith(f"{RELEASES}/assets/"):
            self.assertTrue(self.release["draft"])
            self.release["assets"] = [a for a in self.release["assets"] if str(a["id"]) != path.split("/")[-1]]
            return ""
        elif path == f"{RELEASES}/7" and method == "GET":
            if self.before_verify:
                self.before_verify(self.release)
        else:
            self.fail(command)
        return json.dumps(self.release)

    def test_unstable_release_is_latest_and_allows_retry(self):
        Path("pubspec.yaml").write_text("version: 0.2.2+110\n")
        for path in self.dist.iterdir():
            path.rename(path.with_name(path.name.replace("1.4.0", "0.2.2")))
        with patch(f"{__name__}.TAG", "v0.2.2+123"):
            publish.main()
            self.assertFalse(self.release["prerelease"])
            self.assertEqual(self.latest, "true")
            self.assertEqual(self.title, "Luma 0.2.2 · Build 123")
            self.assertTrue(self.notes.startswith("### 功能\n"))
            self.assertNotRegex(self.notes, "测试版|预发布|未稳定|主版本")
            self.assertNotIn("升级提示", self.notes)
            publish.main()

    def test_only_pending_changes_appear_in_chinese_release(self):
        publish.main()
        self.assertIn("窄屏可以预览对话。", self.notes)
        self.assertNotIn("上次的功能", self.notes)
        self.assertNotIn("Astra", self.notes)
        self.assertNotIn("本次更新", self.notes)
        self.assertNotIn(self.title, self.notes)
        self.assertEqual(re.findall(r"^### (.+)$", self.notes, re.M), ["功能", "安装"])
        self.assertEqual(self.title, "Luma 1.4.0 · Build 123")
        self.assertTrue(self.notes.startswith("### 功能\n"))

    def test_archive_after_publication_and_retry_after_interrupted_writeback(self):
        self.block_archive = True
        with self.assertRaises(subprocess.CalledProcessError):
            publish.main()
        self.assertFalse(self.release["draft"])
        self.block_archive = False
        self.writes.clear()
        publish.main()
        self.assertEqual(self.writes, [("COMMIT", "graphql")])
        self.assertEqual(self.archive, "# 版本记录\n\n## 未发布\n\n## v1.4.0+123\n\n### 功能\n\n- **对话** 窄屏可以预览对话。\n\n"
                         "## v1.4.0+122\n\n- 上次的功能。\n")

    def test_empty_or_malformed_changes_cannot_create_release(self):
        for text in ("## 上一版\n", "# 版本记录\n\n## 未发布\n\n## v1.4.0+122\n\n- 旧版。\n"):
            Path("CHANGELOG.md").write_text(text, encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "CHANGELOG"):
                publish.main()
        self.assertFalse(self.writes)

    def test_same_size_corruption_blocks_publication(self):
        self.corrupt = APK
        with self.assertRaisesRegex(RuntimeError, APK):
            publish.main()
        self.assertTrue(self.release["draft"])

    def test_tag_conflict_without_release_blocks_draft(self):
        self.tag_sha = "b" * 40
        with self.assertRaisesRegex(RuntimeError, re.escape(TAG)):
            publish.main()
        self.assertFalse(self.writes)

    def test_branch_push_cannot_publish(self):
        os.environ["GITHUB_REF"] = "refs/heads/feature"
        with self.assertRaisesRegex(RuntimeError, "master"):
            publish.main()
        self.assertFalse(self.writes)

    def test_pull_request_cannot_publish(self):
        os.environ["GITHUB_EVENT_NAME"] = "pull_request"
        with self.assertRaisesRegex(RuntimeError, "master"):
            publish.main()
        self.assertFalse(self.writes)

    def test_missing_truncated_or_extra_package_blocks_all_writes(self):
        (self.dist / APK).unlink()
        with self.assertRaisesRegex(RuntimeError, APK):
            publish.main()
        (self.dist / APK).write_bytes(b"truncated")
        with self.assertRaisesRegex(RuntimeError, APK):
            publish.main()
        (self.dist / "extra").touch()
        with self.assertRaisesRegex(RuntimeError, "extra"):
            publish.main()
        self.assertFalse(self.writes)

    def test_untrusted_local_manifest_is_rejected(self):
        (self.dist / CHECKS).write_bytes(b"incorrect")
        with self.assertRaisesRegex(RuntimeError, CHECKS):
            publish.main()
        self.assertFalse(self.writes)

    def test_rejects_package_from_another_build(self):
        (self.dist / APK).rename(self.dist / APK.replace("build123", "build122"))
        with self.assertRaisesRegex(RuntimeError, "Unexpected assets"):
            publish.main()
        self.assertFalse(self.writes)

    def test_invalid_version_cannot_create_release(self):
        Path("pubspec.yaml").write_text("version: 1.4.0+invalid\n")
        with self.assertRaisesRegex(RuntimeError, "version"):
            publish.main()
        self.assertFalse(self.writes)

    def test_unexpected_prerelease_flag_blocks_publication(self):
        def change_flag(release):
            release["prerelease"] = True

        self.before_verify = change_flag
        with self.assertRaisesRegex(RuntimeError, "conflicting target or status"):
            publish.main()
        self.assertTrue(self.release["draft"])
        self.assertIsNone(self.latest)

    def test_incomplete_public_release_must_fail_without_edits(self):
        self.tag_sha = SHA
        self.release = {"id": 7, "tag_name": TAG, "target_commitish": SHA, "draft": False,
                        "prerelease": False, "html_url": "public", "assets": []}
        with self.assertRaisesRegex(RuntimeError, "assets"):
            publish.main()
        self.assertFalse(self.writes)

    def test_local_manifest_can_be_reused_after_interruption(self):
        self.corrupt = CHECKS
        with self.assertRaisesRegex(RuntimeError, CHECKS):
            publish.main()
        self.assertTrue(self.release["draft"])
        self.corrupt = None
        publish.main()
        self.assertFalse(self.release["draft"])

    def test_failed_upload_resumes_same_draft_without_replacing_good_files(self):
        self.interrupt = subprocess.CalledProcessError(1, "gh")
        with self.assertRaises(subprocess.CalledProcessError):
            publish.main()
        self.assertTrue(self.release["draft"])
        self.assertEqual(len(self.release["assets"]), 3)
        self.interrupt = None
        self.writes.clear()
        publish.main()
        self.assertEqual([method for method, _ in self.writes], ["POST"] * (len(PACKAGES) + 1 - 3) + ["PATCH", "COMMIT"])
        self.assertFalse(self.release["draft"])

    def test_cancellation_leaves_draft_unpublished(self):
        self.interrupt = KeyboardInterrupt()
        with self.assertRaises(KeyboardInterrupt):
            publish.main()
        self.assertTrue(self.release["draft"])
        self.assertIsNone(self.latest)

    def test_changed_target_or_tag_during_upload_blocks_publish(self):
        for change in (lambda r: r.update(target_commitish="c" * 40),
                       lambda _: setattr(self, "tag_sha", "b" * 40)):
            with self.subTest(change=change):
                self.release = None
                self.before_verify = change
                with self.assertRaisesRegex(RuntimeError, re.escape(TAG)):
                    publish.main()
                self.assertTrue(self.release["draft"])

    def test_bad_remote_asset_state_or_missing_digest_blocks_publish(self):
        for change in (lambda a: a.pop(), lambda a: a.append(a[0]),
                       lambda a: a[0].update(state="starter"), lambda a: a[0].update(size=0),
                       lambda a: a[0].pop("digest"), lambda a: a[0].update(digest=None)):
            with self.subTest(change=change):
                self.release = None
                self.before_verify = lambda r: change(r["assets"])
                with self.assertRaisesRegex(RuntimeError, "asset"):
                    publish.main()
                self.assertTrue(self.release["draft"])

    def test_conflicting_draft_is_untouched(self):
        self.release = {"id": 7, "tag_name": TAG, "target_commitish": "b" * 40, "draft": True,
                        "prerelease": False, "assets": []}
        with self.assertRaisesRegex(RuntimeError, re.escape(TAG)):
            publish.main()
        self.assertFalse(self.writes)

    def test_publish_complete_set_and_verify_read_only_on_retry(self):
        publish.main()
        self.assertFalse(self.release["draft"])
        self.assertEqual(self.latest, "true")
        self.assertEqual({a["name"] for a in self.release["assets"]}, PACKAGES | {CHECKS})
        self.assertEqual((self.dist / CHECKS).read_bytes(), b"".join(
            hashlib.sha256((self.dist / name).read_bytes()).hexdigest().encode() + b"  " + name.encode() + b"\n"
            for name in sorted(PACKAGES)))

        self.writes.clear()
        # A clean rebuild can produce different bytes. Keep the verified public files.
        (self.dist / CHECKS).unlink()
        (self.dist / APK).write_bytes(b"0" * 1_000_000)
        publish.main()
        self.assertFalse(self.writes)
        self.release["assets"][0]["digest"] = "sha256:" + "0" * 64
        with self.assertRaisesRegex(RuntimeError, CHECKS):
            publish.main()
        self.assertFalse(self.writes)

    def test_manual_publish_does_not_promote_older_build(self):
        os.environ["GITHUB_EVENT_NAME"] = "workflow_dispatch"
        self.master = "b" * 40
        publish.main()
        self.assertEqual(self.latest, "false")
        self.assertIsNone(self.archive)
