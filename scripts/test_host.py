import unittest

from check_host import check_host


class HostTests(unittest.TestCase):
    def test_compatible_releases(self):
        for release in ("27.2", "27.2.0", "27.2.1", "27.3", "27.10", "28.0"):
            with self.subTest(release=release):
                check_host("arm64", release, "27.2")

    def test_old_unknown_and_unsupported_hosts(self):
        for release in ("26.12", "27.0.1", "27.1.100", "27", "27.2.0.1", "27.2 RC", ""):
            with self.subTest(release=release), self.assertRaises(ValueError):
                check_host("arm64", release, "27.2")
        with self.assertRaises(ValueError):
            check_host("x86_64", "27.2", "27.2")
        with self.assertRaises(ValueError):
            check_host("arm64", "27.2", "27.2.1")
