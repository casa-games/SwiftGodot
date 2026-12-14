"""Use the root package's exact deployment floor for direct Swift probes."""
import json
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def swift_compiler():
    with tempfile.TemporaryDirectory() as scratch:
        manifest = json.loads(subprocess.check_output([
            "swift", "package", "--package-path", ROOT, "--scratch-path", scratch, "dump-package"
        ]))
    version = next(p["version"] for p in manifest["platforms"] if p["platformName"] == "macos")
    return ["swiftc", "-target", f"arm64-apple-macosx{version}",
            "-swift-version", "6", "-warnings-as-errors", "-parse-as-library"]
