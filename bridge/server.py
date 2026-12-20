"""A personal Tailscale Serve bridge. Run from the repository root with -m."""

from __future__ import annotations

import argparse
import fcntl
import json
import os
import re
import shlex
import shutil
import signal
import socket
import subprocess
import sys
import threading
import time
from http import HTTPStatus
from pathlib import Path

from personalize import agent_name, deck_title

from .engine import MAX_BODY, Failure, Journal, identifier
from .voice import VOICE, Speech

ROOT = Path(
    os.environ.get("DECK_HOME") or Path.home() / ".local" / "share" / "openclaw-deck"
).expanduser()
DNS = r"(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.){2}ts\.net"


def identity(status, login=None):
    me = status.get("Self") or {}
    host = me.get("DNSName", "").rstrip(".").lower()
    if status.get("BackendState") != "Running" or not re.fullmatch(DNS, host):
        raise ValueError("Connect Tailscale and enable MagicDNS and HTTPS first.")
    if not login:
        if me.get("Tags"):
            raise ValueError("For a tagged host, supply the iPhone owner's --login.")
        login = (
            status.get("User", {}).get(str(me.get("UserID")), {}).get("LoginName", "")
        )
    if not re.fullmatch(r"[a-zA-Z0-9_+.@-]{1,254}", login):
        raise ValueError("Specify one untagged Tailscale user's login.")
    return host, login.casefold()


def available(status, port):
    if str(port) in (status.get("TCP") or {}) or any(
        k.endswith(":" + str(port)) for k in status.get("Web", {})
    ):
        raise ValueError("That Serve port is in use. Choose a free --https-port.")
    for group in ("Foreground", "Services"):
        for entry in (status.get(group) or {}).values():
            if isinstance(entry, dict):
                available(entry, port)


def read_json(env):
    if env.get("CONTENT_TYPE", "").split(";")[0].strip().lower() != "application/json":
        raise Failure(415, "Expected JSON.")
    try:
        length = int(env.get("CONTENT_LENGTH", "0"))
    except ValueError:
        length = 0
    if not 0 < length <= MAX_BODY:
        raise Failure(413, "Check capture size.")
    try:
        return json.loads(env["wsgi.input"].read(length).decode("utf-8"))
    except (ValueError, RecursionError):
        raise Failure(400, "Invalid request.") from None


class API:
    def __init__(self, notebook, login, host):
        self.notebook = notebook
        self.login = login.casefold()
        self.host = host.lower()

    def route(self, env):
        # Only tailscaled on a trusted host can supply the identity header.
        if (
            env.get("REMOTE_ADDR") != "127.0.0.1"
            or env.get("HTTP_TAILSCALE_USER_LOGIN", "").casefold() != self.login
            or env.get("HTTP_HOST", "").lower() != self.host
            or env.get("HTTP_X_DECK_CLIENT") != "1"
            or env.get("HTTP_ORIGIN")
            or env.get("QUERY_STRING")
        ):
            raise Failure(403, "Check your Tailscale identity and Serve address.")
        method, path = env["REQUEST_METHOD"], env["PATH_INFO"]
        if (method, path) == ("GET", "/v1/info"):
            return 200, self.notebook.info()
        if env.get("HTTP_X_DECK_NOTEBOOK", "").lower() != self.notebook.key:
            raise Failure(409, "Reconnect to the correct notebook.")
        if (method, path) == ("POST", "/v1/captures"):
            status, uid = self.notebook.add(read_json(env))
            return status, self.notebook.read(uid)
        match = re.fullmatch(r"/v1/captures/([a-fA-F0-9-]{36})(/audio|/retry)?", path)
        if match:
            uid = identifier(match.group(1))
            action = match.group(2)
            if method == "GET" and action != "/retry":
                return 200, self.notebook.read(uid, audio=action == "/audio")
            if method == "POST" and action == "/retry":
                if read_json(env) != {}:
                    raise Failure(400, "Expected an empty request.")
                self.notebook.retry(uid)
                return 202, self.notebook.read(uid)
        raise Failure(404, "Unknown operation.")

    def __call__(self, env, start):
        try:
            code, reply = self.route(env)
        except Failure as exc:
            code, reply = exc.code, {"error": exc.message}
        except Exception as exc:
            print("Request failed:", type(exc).__name__, flush=True)
            code, reply = 500, {"error": "Check the bridge on the host."}
        if isinstance(reply, bytes):
            mime = "audio/mp4"
        else:
            reply = json.dumps(reply, ensure_ascii=True).encode()
            mime = "application/json"
        start(
            str(code) + " " + HTTPStatus(code).phrase,
            [
                ("Content-Type", mime),
                ("Cache-Control", "no-store"),
                ("Content-Length", str(len(reply))),
                ("X-Content-Type-Options", "nosniff"),
            ],
        )
        return [reply]


def cmd(*args):
    return subprocess.run(
        args, capture_output=True, text=True, check=True, timeout=35
    ).stdout


def inspect(args):
    for exe in ("tailscale", "openclaw"):
        if not shutil.which(exe):
            raise ValueError(f"Missing {exe} in PATH.")
    host, login = identity(json.loads(cmd("tailscale", "status", "--json")), args.login)
    available(
        json.loads(cmd("tailscale", "serve", "status", "--json")), args.https_port
    )
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as probe:
            probe.bind(("127.0.0.1", args.port))
    except OSError as exc:
        raise ValueError("Loopback port in use. Pick a free --port.") from exc
    help_text = cmd("openclaw", "agent", "--help")
    if not all(
        k in help_text for k in ["--session-key", "--agent", "--message-file", "--json"]
    ):
        raise ValueError("This OpenClaw CLI lacks the required agent flags.")
    agents = json.loads(cmd("openclaw", "agents", "list", "--json"))
    if not re.fullmatch(r"[a-zA-Z0-9_][a-zA-Z0-9_-]{0,63}", args.agent) or not any(
        a.get("id") == args.agent for a in agents
    ):
        raise ValueError("Choose a configured agent using --agent.")
    authority = host + (":" + str(args.https_port) if args.https_port != 443 else "")
    selected = next(a for a in agents if a.get("id") == args.agent)
    return authority, login, agent_name(selected, args.name)


def run(args):
    from waitress import create_server

    authority, login, name = inspect(args)
    speech = Speech(
        None if args.text else args.model,
        None if args.text or args.no_voice else args.voices.expanduser().resolve(),
    )
    if speech.directory and not (speech.directory / (VOICE + ".onnx")).exists():
        raise ValueError("Run the voice setup first, or supply --no-voice.")
    print("Host, agent and private port checked.", flush=True)
    if args.action == "doctor":
        if speech.name:
            sample = Path(__file__).resolve().parents[1] / "audio" / "w4.m4a"
            speech.transcribe(sample.read_bytes())
            print("Transcribed the sample question locally.")
        if speech.directory:
            speech.speak("The train is in the piano bench.")
            print("Voice encoded. No audio played.")
        if name:
            print("On your Mac, from the same version of Deck, run")
            print(shlex.join(["python3", "personalize.py", "--name", name]))
        else:
            print(
                "No display name found. Defaulting to Deck. Use --name to choose one."
            )
        print("Checks passed. Start the bridge with the same options and serve.")
        return
    state = args.state.expanduser()
    state.mkdir(parents=True, exist_ok=True, mode=0o700)
    if state.stat().st_mode & 0o077:
        raise ValueError("Use a private notebook directory.")
    lock = (state / "lock").open("a")
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    store = Journal(
        state, login, args.agent, speech, title=deck_title(name) if name else None
    )
    server = create_server(
        API(store, login, authority),
        host="127.0.0.1",
        port=args.port,
        max_request_body_size=MAX_BODY,
        threads=4,
        connection_limit=32,
        channel_timeout=45,
        expose_tracebacks=False,
    )
    # Serve lives only as long as this process. Never replace another route.
    proc = subprocess.Popen(
        [
            "tailscale",
            "serve",
            "--https=" + str(args.https_port),
            "http://127.0.0.1:" + str(args.port),
        ],
        stdin=subprocess.DEVNULL,
    )

    def finish(sig, frame):
        raise KeyboardInterrupt

    signal.signal(signal.SIGTERM, finish)
    try:
        threading.Thread(target=server.run, daemon=True).start()
        for _ in range(60):
            if proc.poll() is not None:
                raise ValueError(
                    "Tailscale Serve stopped. Check HTTPS and operator permissions."
                )
            status = json.loads(cmd("tailscale", "serve", "status", "--json"))
            if authority in json.dumps(status) and "127.0.0.1:" + str(
                args.port
            ) in json.dumps(status):
                break
            time.sleep(0.5)
        else:
            raise ValueError("Could not confirm the new route.")
        worker = threading.Thread(target=store.work, daemon=True)
        worker.start()
        print("In Deck on the iPhone, connect to https://" + authority, flush=True)
        while proc.poll() is None and worker.is_alive():
            time.sleep(0.5)
        raise ValueError("The private route or worker stopped.")
    except KeyboardInterrupt:
        print("Stopping the private bridge.")
    finally:
        if proc.poll() is None:
            proc.send_signal(signal.SIGINT)
            try:
                proc.wait(timeout=10)
            except subprocess.TimeoutExpired:
                proc.terminate()
        server.close()
        lock.close()


def options(setup=False):
    parser = argparse.ArgumentParser(
        description="Install Deck and check its dependencies." if setup else __doc__
    )
    if not setup:
        parser.add_argument("action", choices=["doctor", "serve"])
    parser.add_argument(
        "--agent", required=True, help="An existing, dedicated OpenClaw agent ID"
    )
    parser.add_argument(
        "--login",
        help="Single allowed Tailscale login. Defaults to the untagged host owner.",
    )
    parser.add_argument(
        "--port", default=17890, type=int, help="Free IPv4 loopback port"
    )
    parser.add_argument(
        "--https-port",
        default=15443,
        type=int,
        help="Unused Tailscale Serve HTTPS port",
    )
    parser.add_argument(
        "--name", help="Agent display name. Defaults to its OpenClaw identity."
    )
    parser.add_argument("--state", type=Path, default=ROOT / "notebook")
    parser.add_argument(
        "--model", default="small", choices=["base", "small", "large-v3-turbo"]
    )
    parser.add_argument("--voices", type=Path, default=ROOT / "voices")
    parser.add_argument(
        "--text", action="store_true", help="Only typed input and text results"
    )
    parser.add_argument(
        "--no-voice",
        action="store_true",
        help="Transcribe recordings without generating audio replies",
    )
    args = parser.parse_args()
    if not (
        1024 <= args.port <= 65535
        and 1 <= args.https_port <= 65535
        and args.port != args.https_port
    ):
        parser.error("Choose two distinct valid ports.")
    return args


def main():
    os.umask(0o077)
    args = options()
    try:
        run(args)
    except (OSError, ValueError, ImportError, subprocess.SubprocessError) as exc:
        sys.exit(
            "Bridge stopped. "
            + (
                str(exc)
                if isinstance(exc, (ValueError, ImportError))
                else type(exc).__name__ + ". Check the ports, user and dependencies."
            )
        )


if __name__ == "__main__":
    main()
