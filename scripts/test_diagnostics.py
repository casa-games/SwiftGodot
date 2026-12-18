"""Check the standalone diagnostics contract without launching an editor."""
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest


class DiagnosticReceiptTests(unittest.TestCase):
    def test_requires_a_nonempty_clean_run(self):
        probe = Path(__file__).with_name("test-runtime-diagnostics")
        marker = "Verified 1 tests in 1 suites and clean Godot shutdown."
        cases = [
            (marker, True),
            ("", False),
            (marker.replace("1 tests", "0 tests"), False),
            (marker + "\n" + marker, False),
            (marker + "\nOrphan StringName: Test (static: 0, total: 5)", False),
            (marker + "\nLeaked instance: Node", False),
        ]
        with TemporaryDirectory() as tmp:
            path = Path(tmp)
            runner = path / "fake-runner"
            for line, expected in cases:
                with self.subTest(line=line):
                    runner.write_text("#!/bin/sh\ncat <<'END'\n" + line + "\nEND\n")
                    runner.chmod(0o700)
                    (path / "results.json").unlink(missing_ok=True)
                    result = subprocess.run([sys.executable, probe, "--runner", runner,
                                             "--bin-path", path, "--output-dir", path, "all"],
                                            capture_output=True, text=True)
                    self.assertEqual(result.returncode, 0 if expected else 1, result.stderr)
                    row, = json.loads((path / "results.json").read_text())
                    self.assertEqual(row["passed"], expected)
