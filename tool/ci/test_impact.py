"""Exercise impact selection using real temporary Git histories."""
from contextlib import chdir
import json
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import Mock, patch

if __package__:
    from . import impact
else:
    import impact

ALL = ["docs", "ci", "rust", "flutter"]


def git(*args):
    return subprocess.check_output(["git", *args], text=True, timeout=10).strip()


def commit(*names):
    for name in names:
        path = Path(name)
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(name, encoding="utf-8")
    git("add", "-A")
    git("-c", "commit.gpgsign=false", "commit", "-qm", "test")
    return git("rev-parse", "HEAD")


class ImpactTest(unittest.TestCase):
    def setUp(self):
        folder = self.enterContext(TemporaryDirectory())
        self.enterContext(chdir(folder))
        self.enterContext(patch.object(os, "environ", {
            "GITHUB_EVENT_NAME": "push",
            "GITHUB_REPOSITORY": "tan1301230147/Luma",
            "GITHUB_REF": "refs/heads/topic",
            "GITHUB_EVENT_PATH": ".git/event.json",
            "GITHUB_OUTPUT": ".git/output",
            "GITHUB_STEP_SUMMARY": ".git/summary",
        }))
        self.gh = Mock(return_value='[{"tagName":"v1.3.0+103"}]')
        check_output = subprocess.check_output

        def local_only(args, **kwargs):
            if args[0] == "gh":
                self.assertEqual(args[1:3], ["release", "list"])
                self.assertIn("--exclude-drafts", args)
                self.assertNotIn("--exclude-pre-releases", args)
                return self.gh(args)
            self.assertEqual(args[0], "git")
            return check_output(args, **kwargs)

        self.enterContext(patch.object(subprocess, "check_output", local_only))
        git("init", "-q", "-b", "master")
        git("config", "user.name", "CI Fixture")
        git("config", "user.email", "ci@example.invalid")
        git("config", "tag.gpgsign", "false")
        self.base = commit("README.md", "core/src/lib.rs", "lib/ui.dart")

    def run_plan(self, payload=None, sha=None):
        os.environ["GITHUB_SHA"] = sha or git("rev-parse", "HEAD")
        event = payload if payload is not None else {"before": self.base}
        Path(".git/event.json").write_text(json.dumps(event), encoding="utf-8")
        impact.main()
        lines = Path(".git/output").read_text(encoding="utf-8").splitlines()
        values = dict(line.split("=", 1) for line in lines)
        jobs = [row["job"] for row in json.loads(values["matrix"])["include"]]
        return jobs, values["release"]

    def test_doc_only_push_runs_only_docs(self):
        commit("screenshots/chat.png", "README.md")
        self.assertEqual(self.run_plan(), (["docs"], "false"))
        self.assertIn("跳过", Path(".git/summary").read_text(encoding="utf-8"))
        self.gh.assert_not_called()

    def test_modifying_the_native_sdk_pipeline_runs_the_host_integration_check(self):
        for path in ("tool/ci/aimux.sh", "tool/ci/aimux.lock", "tool/ci/verify_aimux.dart"):
            with self.subTest(path=path):
                self.assertEqual(set(impact.required_jobs(path)), {"ci", "flutter"})

    def test_push_combines_commits_including_rename_and_deletion(self):
        Path("scripts").mkdir()
        Path("lib/ui.dart").rename("scripts/build.ps1")
        commit()
        Path("core/src/lib.rs").unlink()
        commit("test/new case.dart")
        self.assertEqual(self.run_plan(), (["ci", "rust", "flutter"], "false"))

    def test_rename_to_docs_preserves_old_code_path(self):
        Path("lib/ui.dart").rename("AGENTS.md")
        commit()
        self.assertEqual(self.run_plan(), (["docs", "flutter"], "false"))

    def test_pull_request_checks_merge_against_base_without_release_access(self):
        os.environ["GITHUB_EVENT_NAME"] = "pull_request"
        os.environ["GITHUB_REF"] = "refs/pull/12/merge"
        commit("tool/ci/test_impact.py")
        payload = {"pull_request": {"base": {"sha": self.base}}}
        self.assertEqual(self.run_plan(payload), (["ci"], "false"))
        self.gh.assert_not_called()

    def test_fork_master_cannot_publish(self):
        os.environ["GITHUB_REPOSITORY"] = "fork/Luma"
        os.environ["GITHUB_REF"] = "refs/heads/master"
        commit("lib/chat.dart")
        self.assertEqual(self.run_plan(), (["flutter"], "false"))
        self.gh.assert_not_called()

    def test_new_branch_and_unavailable_base_run_all(self):
        commit("docs/guide.md")
        for before in ("0" * 40, "f" * 40):
            with self.subTest(before=before):
                self.assertEqual(self.run_plan({"before": before}), (ALL, "false"))
        self.gh.assert_not_called()

    def test_unknown_path_runs_all(self):
        commit("unclassified")
        self.assertEqual(self.run_plan(), (ALL, "false"))

    def test_master_includes_unreleased_code_on_a_docs_push(self):
        os.environ["GITHUB_REF"] = "refs/heads/master"
        git("tag", "v1.3.0+103", self.base)
        unpublished = commit("lib/chat.dart")
        commit("docs/guide.md")
        self.assertEqual(self.run_plan({"before": unpublished}), (ALL, "true"))

    def test_master_only_docs_since_release_no_packages(self):
        os.environ["GITHUB_REF"] = "refs/heads/master"
        git("tag", "v1.3.0+103", self.base)
        commit("docs/guide.md", "CHANGELOG.md", "screenshots/download/Luma-Android-arm64-v8a.apk.svg")
        self.assertEqual(self.run_plan(), (["docs"], "false"))
        self.gh.assert_called_once()

    def test_manual_master_and_no_previous_release(self):
        os.environ["GITHUB_REF"] = "refs/heads/master"
        os.environ["GITHUB_EVENT_NAME"] = "workflow_dispatch"
        self.gh.return_value = "[]"
        self.assertEqual(self.run_plan({}), (ALL, "true"))
        self.gh.assert_called_once()

    def test_release_query_error_propagates_before_emitting_plan(self):
        os.environ["GITHUB_REF"] = "refs/heads/master"
        self.gh.side_effect = subprocess.CalledProcessError(1, "gh")
        with self.assertRaises(subprocess.CalledProcessError):
            self.run_plan()
        self.assertFalse(Path(".git/output").exists())

    def test_checkout_mismatch_blocks_even_for_docs(self):
        commit("docs/guide.md")
        with self.assertRaisesRegex(RuntimeError, "Checkout"):
            self.run_plan(sha=self.base)
        self.assertFalse(Path(".git/output").exists())
