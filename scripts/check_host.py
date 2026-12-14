"""Check the Apple silicon host against the Swift package's deployment target."""
import json
import platform
import re
import subprocess
import tempfile


def version(text):
    if not re.fullmatch(r"[0-9]+\.[0-9]+(?:\.[0-9]+)?", text):
        raise ValueError(f"Invalid macOS release {text!r}")
    return tuple(map(int, (text.split(".") + ["0"])[:3]))


def check_host(machine, observed, minimum):
    if machine != "arm64" or version(observed) < version(minimum):
        raise ValueError(f"Requires Apple silicon and macOS {minimum} or newer, got {machine} macOS {observed}")


def main():
    # Use an isolated scratch directory so this check can run during a build.
    with tempfile.TemporaryDirectory() as scratch:
        manifest = json.loads(subprocess.check_output(
            ["swift", "package", "--scratch-path", scratch, "dump-package"]))
    minimum = {item["platformName"]: item["version"] for item in manifest["platforms"]}["macos"]
    observed = subprocess.check_output(["sw_vers", "-productVersion"], text=True).strip()
    check_host(platform.machine(), observed, minimum)
    print(f"macOS {observed} (minimum {minimum})")


if __name__ == "__main__":
    try:
        main()
    except (OSError, KeyError, ValueError, subprocess.CalledProcessError) as exc:
        raise SystemExit(f"Host check failed: {exc}")
