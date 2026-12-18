"""Exercise the release gate with synthetic GitHub Actions results."""

import json
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

if __package__:
    from .checks import check_gate
else:
    from checks import check_gate


SCRIPT = Path(__file__).with_name("checks.py").resolve()


def results(*jobs, release="true"):
    matrix = {"include": [{"job": name} for name in jobs]}
    return {
        "plan": {
            "result": "success",
            "outputs": {"matrix": json.dumps(matrix), "release": release},
        },
        "checks": {"result": "success", "outputs": dict.fromkeys(jobs, "success")},
    }


class GateTests(unittest.TestCase):
    full = ("docs", "ci", "rust", "flutter")

    def test_missing_readme_image_fails_public_docs_check(self):
        with TemporaryDirectory() as folder:
            subprocess.run(["git", "init", "-q"], cwd=folder, timeout=20, check=True)
            Path(folder, "README.md").write_text('<img src="screenshots/chat.png" width="31%">', encoding="utf-8")
            subprocess.run(["git", "add", "README.md"], cwd=folder, timeout=20, check=True)
            result = subprocess.run([sys.executable, str(SCRIPT), "docs"], cwd=folder,
                                    capture_output=True, timeout=20)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(b"screenshots/chat.png", result.stderr)

    def test_release_only_after_complete_regression(self):
        self.assertTrue(check_gate(results(*self.full)))
        for jobs in [("docs",), ("rust", "flutter"), self.full]:
            self.assertFalse(check_gate(results(*jobs, release="false")))

    def test_unsuccessful_job_blocks_even_with_green_outputs(self):
        for job in ("plan", "checks"):
            for status in ("failure", "cancelled", "skipped"):
                with self.subTest(job=job, status=status):
                    needs = results(*self.full)
                    needs[job]["result"] = status
                    with self.assertRaises(ValueError):
                        check_gate(needs)

    def test_each_required_check_must_record_success(self):
        for job in self.full:
            for status in ("failure", "cancelled", "skipped", None):
                with self.subTest(job=job, status=status):
                    needs = results(*self.full)
                    outputs = needs["checks"]["outputs"]
                    if status:
                        outputs[job] = status
                    else:
                        del outputs[job]
                    with self.assertRaisesRegex(ValueError, job):
                        check_gate(needs)

    def test_malformed_or_reduced_plan_cannot_release(self):
        for jobs in [(), ("unknown",), ("docs", "ci", "rust"), (*self.full, "docs")]:
            with self.subTest(jobs=jobs), self.assertRaises(ValueError):
                check_gate(results(*jobs))
        with self.assertRaises(ValueError):
            check_gate(results(*self.full, release=""))
        with self.assertRaises(ValueError):
            check_gate(results("unknown", release="false"))
        with self.assertRaises(ValueError):
            check_gate(results(release="false"))

    def test_failure_summary_names_checks_that_never_reported(self):
        needs = results(*self.full)
        needs["checks"]["result"] = "failure"
        needs["checks"]["outputs"]["ci"] = "failure"
        del needs["checks"]["outputs"]["flutter"]
        with TemporaryDirectory() as root:
            output, summary = Path(root, "output"), Path(root, "summary")
            run = subprocess.run(
                [sys.executable, SCRIPT, "gate"], capture_output=True, timeout=10,
                env={**os.environ, "NEEDS": json.dumps(needs),
                     "GITHUB_OUTPUT": str(output), "GITHUB_STEP_SUMMARY": str(summary)},
            )
            self.assertNotEqual(run.returncode, 0)
            self.assertFalse(output.exists() and output.read_text())
            report = summary.read_text(encoding="utf-8")
            self.assertIn("ci", report)
            self.assertIn("flutter", report)
