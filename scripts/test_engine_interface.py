import unittest

from engine_interface import check_imports


def check(fields):
    source = "func loadGodotInterface() { gi = GodotInterface(" + fields + ") }"
    return check_imports(source, [
        {"name": "current"},
        {"name": "old", "deprecated": {"since": "4.7", "replace_with": "current"}},
    ])


class InterfaceTests(unittest.TestCase):
    def test_uses_literal_names_and_ignores_comments(self):
        fields = """
            // skipped: load("old"),
            renamed: load(
                "current"
            ),
            /* extra: load("missing"), */
            feature: loadOptional("current"),
        """
        self.assertEqual(check(fields), (1, 1))

    def test_both_loader_kinds_reject_missing_and_deprecated_imports(self):
        for loader, kind in (("load", "required"), ("loadOptional", "optional")):
            with self.subTest(loader=loader):
                with self.assertRaises(ValueError) as caught:
                    check(f'first: {loader}("unknown"), second: {loader}("old")')
                self.assertIn(f"{kind} unknown is missing", str(caught.exception))
                self.assertIn(f"{kind} old deprecated since 4.7, use current", str(caught.exception))

    def test_empty_or_partially_unrecognized_table_fails_closed(self):
        for fields in ("", 'valid: load("current"), hidden: load(other)',
                       'valid: load("current"), hidden: fetch("old")'):
            with self.subTest(fields=fields), self.assertRaises(ValueError):
                check(fields)

    def test_out_of_table_import_cannot_bypass_inventory(self):
        source = 'func loadGodotInterface() { _ = loadOptional("old"); gi = GodotInterface(a: load("ok")) }'
        with self.assertRaisesRegex(ValueError, "inside the GodotInterface initializer"):
            check_imports(source, [{"name": "ok"}])
