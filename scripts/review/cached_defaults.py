#!/usr/bin/env python3
"""Compare four macOS SwiftGodot Debug runtimes against identical 4.8 lifecycle fixtures."""

import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile

BASE = "3a4b608044504c86edf1e9d54441cbcd0f883d49"
ARMS = ("base", "followup", "automatic", "combined")
FIXTURES = ("LifecycleDefaultExtension", "LifecycleExtensionA", "LifecycleExtensionB")
WARNING = """Instantiated LifecycleDefaultResource used as default value for LifecycleDefaultNode's "data" property."""
ERROR = re.compile(r"^\s*(?:(?:SCRIPT|USER) )?ERROR:", re.MULTILINE)


def inspect_result(result, log):
    """Check positive evidence and diagnostics independently of process status."""
    scenario = result["scenario"]
    errors = [line for line in log.splitlines() if ERROR.match(line)]
    marker = WARNING if scenario == "defaults" else "LIFECYCLE_UNLOAD_OK"
    passed = (result["passed"] and result["returncode"] == 0 and not result["timed_out"]
              and marker in log and not errors and result["exit_instance_leaks"] <= int(scenario == "defaults"))
    return {"passed": passed, "exit": result["returncode"], "errors": errors,
            "exit_instance_leaks": result["exit_instance_leaks"], "marker": marker in log}


def digest(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def run(runner, godot, libraries, dest):
    home = dest / "home"
    home.mkdir(parents=True)
    env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(dest))
    for name in ("XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME"):
        env[name] = str(home / name)
    with (dest / "runner.log").open("w") as output:
        launch = subprocess.run([sys.executable, "-IB", runner, "--godot", godot,
                                 "--bin-path", libraries, "--output-dir", dest],
                                env=env, stdout=output, stderr=subprocess.STDOUT)
    results = json.loads((dest / "results.json").read_text())
    if [row["scenario"] for row in results] != ["defaults", "unload"]:
        raise ValueError(f"Incomplete lifecycle report in {dest}")
    checks = {row["scenario"]: inspect_result(row, (dest / (row["scenario"] + ".log")).read_text(errors="replace"))
              for row in results}
    passed = launch.returncode == 0 and all(row["passed"] for row in checks.values())
    return {"passed": passed, "runner_exit": launch.returncode, **checks}


def compare(args):
    # Use the precise upstream fixture and checker even when invoked from a newer fork.
    archive = subprocess.check_output(["git", "-C", args.repo, "archive", BASE,
                                       "scripts/test-runtime-lifecycle", "Tests/RuntimeLifecycle"])
    godot = Path(args.godot).resolve(strict=True)
    version = subprocess.check_output([godot, "--version"], text=True).strip()
    if not version.startswith("4.8.stable.official.6b1d9928"):
        raise ValueError(f"Expected official Godot 4.8 stable, got {version}")
    output = args.output_dir.resolve()
    output.mkdir(parents=True, exist_ok=False)
    with tempfile.TemporaryDirectory(dir=output) as work:
        root = Path(work)
        with tarfile.open(fileobj=io.BytesIO(archive)) as tar:
            tar.extractall(root, filter="data")
        runner = root / "scripts/test-runtime-lifecycle"
        # Keep the three extension binaries fixed. Swap only their dynamic dependency.
        fixtures = [args.base / f"lib{name}.dylib" for name in FIXTURES]
        for fixture in fixtures:
            linked = subprocess.check_output(["otool", "-L", fixture], text=True)
            if "@rpath/libSwiftGodot.dylib" not in linked:
                raise ValueError(f"{fixture} must use the shared SwiftGodot runtime")
        runtimes = {name: getattr(args, name) / "libSwiftGodot.dylib" for name in ARMS}
        hashes = {name: digest(path) for name, path in runtimes.items()}
        if len(set(hashes.values())) != len(ARMS):
            raise ValueError("Every arm must use a distinct runtime binary")
        report = {"fixture_revision": BASE, "godot": version, "runtimes": hashes,
                  "fixtures": {path.name: digest(path) for path in fixtures}, "runs": []}
        for name, runtime in runtimes.items():
            directory = root / name
            directory.mkdir()
            for library in [*fixtures, runtime]:
                shutil.copy2(library, directory)
        for i in range(args.rounds):
            for name in (ARMS if i % 2 == 0 else reversed(ARMS)):
                row = run(runner, godot, root / name, output / str(i + 1) / name)
                report["runs"].append({"round": i + 1, "arm": name, **row})
                print(i + 1, name, *(f"{case}={'PASS' if row[case]['passed'] else 'FAIL'} "
                                      f"(exit {row[case]['exit']}, {len(row[case]['errors'])} errors)"
                                      for case in ("defaults", "unload")), flush=True)
        (output / "comparison.json").write_text(json.dumps(report, indent=2) + "\n")
        return 0 if all(row["passed"] for row in report["runs"]) else 1


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=Path(__file__).resolve().parents[2],
                        help="Local Git checkout containing the pinned 4.8 source")
    parser.add_argument("--godot", type=Path, required=True, help="Path to official Godot 4.8 stable")
    parser.add_argument("--output-dir", type=Path, required=True, help="Fresh evidence directory")
    for arm in ARMS:
        parser.add_argument("--" + arm, type=Path, required=True, help="SwiftPM fixture binary directory")
    parser.add_argument("--rounds", type=int, default=2)
    args = parser.parse_args()
    if args.rounds < 1:
        parser.error("--rounds must be positive")
    try:
        sys.exit(compare(args))
    except (OSError, ValueError, subprocess.CalledProcessError, KeyError) as error:
        parser.error(str(error))
