"""Create a private Python environment, install speech tools and run diagnostics."""

import os
import shlex
import subprocess
import sys
from pathlib import Path

from .server import ROOT, inspect, options
from .voice import VOICE

REPO = Path(__file__).resolve().parents[1]


def execute(*args):
    subprocess.run(args, check=True, cwd=REPO)


def main():
    os.umask(0o077)
    if sys.version_info < (3, 11):
        sys.exit("Use Python 3.11 or newer. Tested with Python 3.12 on Linux.")
    if os.geteuid() == 0:
        sys.exit("Run as the owner of your OpenClaw instance, without sudo.")
    flags = sys.argv[1:]
    args = options(setup=True)
    root = ROOT.resolve()
    if (
        not ROOT.is_absolute()
        or ROOT.is_symlink()
        or root == REPO
        or REPO in root.parents
    ):
        sys.exit("Choose an absolute DECK_HOME outside the checkout.")
    inspect(args)
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    if root.stat().st_uid != os.getuid() or root.stat().st_mode & 0o077:
        sys.exit("Use an owner-only DECK_HOME directory with mode 700.")
    env = root / "venv"
    marker = env / ".openclaw-deck"
    if env.exists() and (env.is_symlink() or not marker.is_file()):
        sys.exit("Unrecognized venv. Choose a new DECK_HOME.")
    if not env.exists():
        execute(sys.executable, "-m", "venv", str(env))
        marker.touch()
    python = str(env / "bin" / "python")
    packages = (REPO / "bridge" / "requirements.txt").read_text().splitlines()
    if args.text:
        packages = [p for p in packages if p.startswith("waitress==")]
    elif args.no_voice:
        packages = [
            p for p in packages if p.startswith(("waitress==", "faster-whisper=="))
        ]
    execute(
        python,
        "-m",
        "pip",
        "install",
        "--disable-pip-version-check",
        "--only-binary=:all:",
        *packages,
    )
    execute(python, "-m", "pip", "check")

    if not (args.text or args.no_voice):
        voices = args.voices.expanduser().resolve()
        voices.mkdir(mode=0o700, parents=True, exist_ok=True)
        if not all(
            (voices / (VOICE + ext)).is_file() for ext in (".onnx", ".onnx.json")
        ):
            execute(
                python,
                "-m",
                "piper_tts.download_voices",
                "--data-dir",
                str(voices),
                VOICE,
            )
    execute(python, "-m", "bridge.server", "doctor", *flags)
    print("Start from the same checkout with")
    print(shlex.join([python, "-m", "bridge.server", "serve", *flags]))


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as exc:
        sys.exit(f"Setup stopped at {Path(exc.cmd[0]).name} (exit {exc.returncode}).")
    except (OSError, ValueError, subprocess.TimeoutExpired) as exc:
        sys.exit(f"Setup stopped. {exc}")
