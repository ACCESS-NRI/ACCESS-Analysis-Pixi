"""Exercise actual Python startup in isolated environments, without network access."""

import json
import os
import pwd
import subprocess
import sys
import tempfile
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]


class UsageTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="pixi-usage-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.logs = self.root / "logs"
        self.env = {**os.environ, "ACCESS_PIXI_USAGE_ROOT": str(self.logs),
                    "PYTHONNOUSERSITE": "1", "USER": "not-the-real-account"}
        for key in ("PYTHONPATH", "PYTHONHOME", "ACCESS_PIXI_USAGE_DISABLED"):
            self.env.pop(key, None)
        self.user = pwd.getpwuid(os.getuid()).pw_name
        self.python = self.install("env", "py313")

    def install(self, name, core):
        prefix = self.root / name
        subprocess.run([sys.executable, "-m", "venv", "--without-pip", str(prefix)],
                       env=self.env, check=True, capture_output=True)
        python = prefix / "bin/python"
        subprocess.run([str(python), str(REPO / "runtime/install-usage.py"),
                        core, str(prefix), "/release/r-test"],
                       env={**self.env, "ACCESS_PIXI_USAGE_DISABLED": "1"},
                       check=True, capture_output=True)
        (self.logs / f"are-pixi-{core}").mkdir(parents=True, exist_ok=True)
        return python

    def run_python(self, python=None, **overrides):
        result = subprocess.run([str(python or self.python), "-c", "print('analysis ran')"],
                                env={**self.env, **overrides}, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, "analysis ran\n")
        self.assertEqual(result.stderr, "")

    def records(self, core="py313"):
        path = self.logs / f"are-pixi-{core}" / self.user / "imports.jsonl"
        return [json.loads(line) for line in path.read_text().splitlines()] if path.exists() else []

    def test_start_counts_real_account_once_and_keeps_payload_minimal(self):
        self.assertEqual(self.records(), [])
        self.run_python()
        self.run_python()
        records = self.records()
        self.assertEqual(len(records), 1)
        self.assertEqual(records[0]["user"], self.user)
        self.assertEqual(records[0]["release"], "r-test")
        self.assertTrue(records[0]["timestamp"].endswith("+00:00"))
        self.assertEqual(set(records[0]), {"timestamp", "user", "release"})

    def test_setup_suppression_does_not_hide_later_use(self):
        self.run_python(ACCESS_PIXI_USAGE_DISABLED="1")
        self.assertEqual(self.records(), [])
        self.run_python()
        self.assertEqual(len(self.records()), 1)

    def test_concurrent_workers_share_a_daily_marker(self):
        with ThreadPoolExecutor(max_workers=8) as pool:
            list(pool.map(lambda _: self.run_python(), range(24)))
        self.assertEqual(len(self.records()), 1)

    def test_missing_sink_is_nonfatal_and_retried(self):
        environment = self.logs / "are-pixi-py313"
        environment.rmdir()
        self.run_python()
        self.assertEqual(self.records(), [])
        environment.mkdir()
        self.run_python()
        self.assertEqual(len(self.records()), 1)

    def test_unwritable_sink_is_nonfatal_and_retried(self):
        environment = self.logs / "are-pixi-py313"
        environment.chmod(0o500)
        try:
            self.run_python()
            self.assertEqual(self.records(), [])
        finally:
            environment.chmod(0o700)
        self.run_python()
        self.assertEqual(len(self.records()), 1)

    def test_cores_are_separate_and_new_jobs_keep_the_same_account(self):
        second_job = self.install("second-job", "py313")
        other_core = self.install("other-core", "py314")
        self.run_python()
        self.run_python(second_job)
        self.run_python(other_core)
        self.assertEqual(len(self.records()), 2)
        self.assertEqual(len(self.records("py314")), 1)
        self.assertEqual({r["user"] for r in self.records() + self.records("py314")}, {self.user})

    def test_invalid_config_is_nonfatal(self):
        config = next(self.python.parent.parent.glob("lib/python*/site-packages/_access_pixi_usage.json"))
        config.write_text("broken JSON")
        self.run_python()
        self.assertEqual(self.records(), [])


if __name__ == "__main__":
    unittest.main()
