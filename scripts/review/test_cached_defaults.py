"""Diagnostic checks for the separate editor and extension unload cases."""

import unittest

from cached_defaults import WARNING, inspect_result


class LifecycleChecks(unittest.TestCase):
    def check(self, text, scenario="defaults", **changes):
        row = dict(scenario=scenario, returncode=0, timed_out=False, passed=True, exit_instance_leaks=0)
        return inspect_result({**row, **changes}, text)["passed"]

    def test_zero_exit_cannot_hide_errors(self):
        for error in ["ERROR: Cannot get class 'LifecycleDefaultResource'.",
                      'ERROR: Parameter "mb" is null.', '  SCRIPT ERROR: Failed']:
            with self.subTest(error=error):
                self.assertFalse(self.check(WARNING + "\n" + error))

    def test_requires_positive_evidence_and_clean_exit(self):
        self.assertFalse(self.check(""))
        self.assertFalse(self.check(WARNING, returncode=1))
        self.assertFalse(self.check(WARNING, timed_out=True))
        self.assertFalse(self.check(WARNING, passed=False))

    def test_only_defaults_permits_one_cached_instance(self):
        self.assertTrue(self.check(WARNING, exit_instance_leaks=1))
        self.assertFalse(self.check(WARNING, exit_instance_leaks=2))
        self.assertTrue(self.check("LIFECYCLE_UNLOAD_OK", "unload"))
        self.assertFalse(self.check("LIFECYCLE_UNLOAD_OK", "unload", exit_instance_leaks=1))
        self.assertFalse(self.check(WARNING, "unload"))
