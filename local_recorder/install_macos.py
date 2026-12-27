"""Install the local recorder as a per-user macOS launchd service."""

import argparse
import os
import plistlib
import subprocess
import sys
from pathlib import Path


LABEL = "com.smartdoorbell.local-recorder"
PLIST = Path.home() / "Library" / "LaunchAgents" / f"{LABEL}.plist"
DOMAIN = f"gui/{os.getuid()}"


def launchctl(*arguments: str) -> subprocess.CompletedProcess:
    return subprocess.run(["launchctl", *arguments], check=False, capture_output=True, text=True)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("install", "uninstall", "status"))
    parser.add_argument("--config", type=Path, default=Path.home() / ".config/doorbell/recorder.json")
    args = parser.parse_args()
    if args.command == "status":
        result = launchctl("print", f"{DOMAIN}/{LABEL}")
        print(result.stdout if result.returncode == 0 else "Recorder service is not running.")
        return
    if args.command == "uninstall":
        launchctl("bootout", DOMAIN, str(PLIST))
        PLIST.unlink(missing_ok=True)
        print("Recorder service removed.")
        return
    config = args.config.expanduser().resolve()
    if not config.is_file():
        parser.error(f"Create the receiver settings first: {config}")
    log = Path.home() / "Library" / "Logs" / "DoorbellRecorder.log"
    log.parent.mkdir(parents=True, exist_ok=True)
    values = {
        "Label": LABEL,
        "ProgramArguments": [
            sys.executable,
            str(Path(__file__).parent / "recorder.py"),
            "run", "--config", str(config), "--host", "0.0.0.0",
        ],
        "RunAtLoad": True,
        "KeepAlive": True,
        "StandardOutPath": str(log),
        "StandardErrorPath": str(log),
        "WorkingDirectory": str(Path(__file__).parent.parent),
    }
    PLIST.parent.mkdir(parents=True, exist_ok=True)
    launchctl("bootout", DOMAIN, str(PLIST))
    PLIST.write_bytes(plistlib.dumps(values))
    result = launchctl("bootstrap", DOMAIN, str(PLIST))
    if result.returncode:
        parser.error(result.stderr.strip())
    print(f"Recorder service started. Log: {log}")


if __name__ == "__main__":
    main()
