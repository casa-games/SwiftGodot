import contextlib
import copy
import io
import json
from pathlib import Path
import runpy
import sys
import tempfile
import unittest
from unittest.mock import patch

from engine_api import changes, fingerprint


class EngineAPITests(unittest.TestCase):
    def setUp(self):
        self.api = dict(
            header=dict(version_major=4, version_minor=9, version_patch=0, version_status="dev",
                        version_build="custom_build", precision="single"),
            classes=[dict(name="Example", methods=[dict(name="call", hash=123)],
                          enums=[dict(name="Mode", values=[dict(name="ONE", value=1)])])],
            builtin_class_sizes=[dict(build_configuration="float_64", sizes=[])],
        )

    def test_rejects_wrong_editor_and_precision(self):
        version = "4.9.dev.custom_build.abcdef123"
        revision = "abcdef123" + "0" * 31
        encoded = json.dumps(self.api).encode()
        pin = fingerprint(revision, version, encoded, b"h", b"i")
        self.assertEqual(pin["revision"], revision)
        for rev, observed in [(revision[:9], version), ("a" * 40, version), (revision, version + "1"),
                              (revision, version.replace("custom_build", "official"))]:
            with self.subTest(rev=rev, observed=observed), self.assertRaises(ValueError):
                fingerprint(rev, observed, encoded, b"h", b"i")
        with self.assertRaisesRegex(ValueError, "C header"):
            fingerprint(revision, version, encoded, b"", b"i")
        with self.assertRaisesRegex(ValueError, "class declarations"):
            fingerprint(revision, version, json.dumps(dict(self.api, classes=[])).encode(), b"h", b"i")
        self.api["header"]["precision"] = "double"
        with self.assertRaisesRegex(ValueError, "precision"):
            fingerprint(revision, version, json.dumps(self.api).encode(), b"h", b"i")

    def test_reports_method_hashes_enum_values_properties_and_layout(self):
        updated = copy.deepcopy(self.api)
        cls = updated["classes"][0]
        cls["methods"][0]["hash"] = 456
        cls["properties"] = [dict(name="new_property", type="bool")]
        cls["enums"][0]["values"].clear()
        updated["builtin_class_sizes"][0]["sizes"].append(dict(name="int", size=8))
        result = changes(self.api, updated)
        self.assertEqual(result["counts"], {"added": 1, "changed": 1, "removed": 1})
        self.assertEqual(result["added"], ["classes.Example.properties.new_property"])
        self.assertEqual(result["removed"], ["classes.Example.enums.Mode.values.ONE"])
        self.assertEqual(result["changed"]["classes.Example.methods.call"]["before"]["hash"], 123)
        self.assertEqual(result["changed"]["classes.Example.methods.call"]["after"]["hash"], 456)
        self.assertEqual(result["sections"], ["builtin_class_sizes", "classes"])

    def test_no_duplicate_names_or_hidden_argument_reordering(self):
        method = self.api["classes"][0]["methods"][0]
        method["arguments"] = [dict(name="first", type="int"), dict(name="second", type="int")]
        updated = copy.deepcopy(self.api)
        updated["classes"][0]["methods"][0]["arguments"].reverse()
        self.assertEqual(changes(self.api, updated)["counts"]["changed"], 1)
        self.api["classes"].append(self.api["classes"][0])
        with self.assertRaisesRegex(ValueError, "Duplicate"):
            changes(self.api, updated)

    def test_check_is_read_only_and_failed_refresh_preserves_all_inputs(self):
        main = runpy.run_path(str(Path(__file__).with_name("check-engine-api")))["main"]
        with tempfile.TemporaryDirectory() as scratch:
            folder = Path(scratch)
            files = {name: folder / name for name in ("API", "HEADER", "ENTRY", "PIN")}
            revision = "8" * 40
            version = "4.9.dev.custom_build.888888888"
            api = json.dumps(self.api).encode()
            interface = b'{"interface":[{"name":"needed"}]}'
            files["PIN"].write_text(json.dumps(fingerprint(revision, version, api, b"old", interface)))
            files["API"].write_bytes(api)
            files["HEADER"].write_bytes(b"old")
            files["ENTRY"].write_text('func setup(){ gi = GodotInterface(fn: load("needed")) }')

            def invoke(*args, native=interface):
                editor = (version, api, b"updated", native)
                with (patch.dict(main.__globals__, files, export=lambda _: editor),
                      patch.object(sys, "argv", ["check", "--godot", sys.executable, *args]),
                      contextlib.redirect_stdout(io.StringIO())):
                    main()

            before = [p.read_bytes() for p in files.values()]
            with self.assertRaisesRegex(SystemExit, "disagree"):
                invoke()
            with self.assertRaisesRegex(ValueError, "needed is missing"):
                invoke("--refresh", "--revision", revision, native=b'{"interface":[]}')
            self.assertEqual(before, [p.read_bytes() for p in files.values()])
            report = folder / "reports/diff.json"
            invoke("--refresh", "--revision", revision, "--report", str(report))
            self.assertEqual(files["HEADER"].read_bytes(), b"updated")
            self.assertEqual(json.loads(report.read_bytes())["after"], json.loads(files["PIN"].read_bytes()))
            invoke()
