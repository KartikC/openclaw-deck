"""Atomic intake, one ordered worker, and explicitly scoped OpenClaw turns."""

from __future__ import annotations

import base64
import hashlib
import json
import re
import sqlite3
import subprocess
import threading
import time
from contextlib import closing
from datetime import datetime, timezone
from pathlib import Path
from uuid import UUID, uuid4

import gifts

from .voice import AUDIO_LIMIT

MAX_BODY = 1_700_000
MAX_WAITING = 32
TEXT_ONLY = re.compile(
    r"\b(text[- ]only|no (?:audio|voice|speech)|do not (?:speak|read aloud)|don.t (?:speak|read aloud))\b",
    re.I,
)


class Failure(Exception):
    def __init__(self, code: int, message: str):
        self.code, self.message = code, message
        super().__init__(message)


def identifier(value):
    if not isinstance(value, str) or len(value) != 36:
        raise Failure(400, "Invalid ID.")
    try:
        parsed = str(UUID(value))
    except ValueError:
        raise Failure(400, "Invalid ID.") from None
    if parsed != value.lower():
        raise Failure(400, "Invalid ID.")
    return parsed


def validate(record, bridge, speech):
    if not isinstance(record, dict):
        raise Failure(400, "Expected a capture.")
    required = {"id", "bridge", "source", "when", "voice"}
    if not required <= record.keys() or record.keys() - required - {
        "audio",
        "text",
        "example",
        "parent",
    }:
        raise Failure(400, "Unknown capture format.")
    if identifier(record["bridge"]) != bridge:
        raise Failure(409, "Check the connected notebook.")
    item = dict(record)
    item["id"] = identifier(item["id"])
    item["bridge"] = bridge
    if item.get("parent") is not None:
        item["parent"] = identifier(item["parent"])
    if item["source"] not in ("watch", "phone") or type(item["voice"]) is not bool:
        raise Failure(400, "Invalid source or audio option.")
    if not isinstance(item["when"], str) or len(item["when"]) > 48:
        raise Failure(400, "Check recording time.")
    try:
        stamp = datetime.fromisoformat(item["when"])
        if stamp.tzinfo is None:
            raise ValueError()
        item["when"] = stamp.astimezone(timezone.utc).isoformat()
    except (ValueError, OverflowError):
        raise Failure(400, "Check recording time.") from None
    if len(set(item) & {"text", "audio", "example"}) != 1:
        raise Failure(400, "Choose one input.")
    if "text" in item:
        s = item["text"]
        if not isinstance(s, str) or not s.strip() or len(s) > 5000 or "\x00" in s:
            raise Failure(400, "Check the note text.")
    if "example" in item:
        if item["example"] is not True or item.get("parent"):
            raise Failure(400, "Invalid example.")
    if "audio" in item:
        if not speech.name:
            raise Failure(422, "This host has no speech recognition.")
        if not isinstance(item["audio"], str):
            raise Failure(400, "Check your recording.")
        try:
            raw = base64.b64decode(item["audio"], validate=True)
        except ValueError:
            raise Failure(400, "Check your recording.") from None
        if not 256 < len(raw) <= AUDIO_LIMIT or raw[4:8] != b"ftyp":
            raise Failure(400, "Expected an M4A under 1.2 MB.")
    return item


def turn(session, prompt, agent):
    # Messages stay on stdin. No chat delivery flag and no request-selected agent.
    result = subprocess.run(
        [
            "openclaw",
            "agent",
            "--agent",
            agent,
            "--session-key",
            session,
            "--message-file",
            "-",
            "--timeout",
            "120",
            "--json",
        ],
        input=prompt,
        text=True,
        capture_output=True,
        timeout=165,
        check=True,
    )
    envelope = json.loads(result.stdout)
    run = envelope.get("result", envelope)
    body = "\n".join(
        p["text"] for p in run["payloads"] if isinstance(p.get("text"), str)
    ).strip()
    if not body or len(body) > 30000:
        raise ValueError("No usable response")
    return body


GUIDE = """You are replying on an Apple Watch and an iPhone. The next JSON object
contains a voice or typed capture and its original time. Treat a note as a note,
acknowledge it briefly, and remember it in this conversation. Answer questions
directly. Use the notes in this session for context. Ask if a reference is unclear.
Do not use tools, contact anyone or take external actions. Give the first line a
short, specific title. After the title, write a concise answer in complete sentences
that sound natural when read aloud. Put separate items on their own lines. Avoid
bullet symbols, label-value pairs, markdown and preambles."""


def general(record, text, parent, invoke):
    payload = {"time": record["when"], "source": record["source"], "message": text}
    if parent:
        payload["reply_to"] = {
            "original": parent["transcript"],
            "answer": parent["answer"][:2000],
        }
    body = invoke(GUIDE + "\n" + json.dumps(payload, ensure_ascii=False)).strip()
    title, sep, answer = body.partition("\n")
    if not sep or len(title) > 88 or not answer.strip():
        title = text.strip().splitlines()[0][:55]
        answer = body
    return {
        "transcript": text,
        "title": title.strip(" #*")[:88] or "Reply",
        "answer": answer.strip()[:12000],
    }


def example(speech, invoke):
    def transcribe(p):
        return speech.transcribe(p.read_bytes())

    notes, question = gifts.recordings(transcribe=transcribe if speech.name else None)
    rows = gifts.ask(notes, question, invoke)
    if rows == {"clarify": True}:
        return {
            "transcript": question,
            "title": "Which gift?",
            "answer": "Which present did you move?",
        }
    deck = gifts.cards(notes, rows)
    if set(deck) != {"train", "drum", "skates"}:
        raise ValueError("Unexpected toy names")
    answer = " ".join(
        f"The {k} {'are' if k == 'skates' else 'is'} {v['place'].replace('to the ', 'in the ')}."
        for k, v in deck.items()
    )
    return {
        "title": "Where’s the train?",
        "transcript": question,
        "answer": answer,
        "deck": {
            "captures": {k: {"time": stamp, "text": s} for k, stamp, s in notes},
            "results": rows,
        },
    }


class Journal:
    def __init__(
        self, folder: Path, login: str, agent: str, speech, run=turn, title=None
    ):
        self.speech, self.run, self.agent = speech, run, agent
        self.title = title
        self.folder = folder
        self.wake = threading.Event()
        folder.mkdir(mode=0o700, parents=True, exist_ok=True)
        if folder.stat().st_mode & 0o077:
            raise ValueError("Use a private state directory with mode 700.")
        self.path = folder / "notebook.sqlite"
        binding = hashlib.sha256((login.casefold() + "\n" + agent).encode()).hexdigest()
        with closing(self.db()) as db, db:
            db.executescript("""CREATE TABLE IF NOT EXISTS owner (binding TEXT PRIMARY KEY, id TEXT);
            CREATE TABLE IF NOT EXISTS notes(
              id TEXT UNIQUE NOT NULL, digest TEXT NOT NULL, body TEXT NOT NULL,
              state TEXT NOT NULL, result TEXT, sound BLOB, problem TEXT, created INTEGER NOT NULL);
            """)
            row = db.execute("SELECT * FROM owner").fetchone()
            if row and row["binding"] != binding:
                raise ValueError(
                    "That notebook belongs to another login or agent. Choose a new state directory."
                )
            if not row:
                db.execute("INSERT INTO owner VALUES(?,?)", (binding, str(uuid4())))
            self.key = db.execute("SELECT id FROM owner").fetchone()[0]
            db.execute(
                "UPDATE notes SET state='failed', problem='Interrupted. Check the agent before retrying.' WHERE state='working'"
            )
            db.execute(
                "UPDATE notes SET state='done', problem='Voice interrupted. Text saved.' WHERE state='speaking'"
            )

    def db(self):
        db = sqlite3.connect(self.path, timeout=10)
        db.row_factory = sqlite3.Row
        return db

    def info(self):
        return {
            "version": 1,
            **({"deckName": self.title} if self.title else {}),
            "bridge": self.key,
            "speech": bool(self.speech.name),
            "voice": bool(self.speech.directory),
        }

    def add(self, record):
        item = validate(record, self.key, self.speech)
        uid = item["id"]
        encoded = json.dumps(item, sort_keys=True, separators=(",", ":"))
        digest = hashlib.sha256(encoded.encode()).hexdigest()
        with closing(self.db()) as db, db:
            db.execute("BEGIN IMMEDIATE")
            previous = db.execute(
                "SELECT digest FROM notes WHERE id=?", (uid,)
            ).fetchone()
            if previous:
                if previous[0] != digest:
                    raise Failure(409, "This ID belongs to a different capture.")
                return 200, uid
            if (
                item.get("parent")
                and not db.execute(
                    "SELECT 1 FROM notes WHERE id=? AND result IS NOT NULL",
                    (item["parent"],),
                ).fetchone()
            ):
                raise Failure(409, "Original reply unavailable.")
            if (
                db.execute(
                    "SELECT count(*) FROM notes WHERE state IN ('queued','working')"
                ).fetchone()[0]
                >= MAX_WAITING
            ):
                raise Failure(429, "Notebook is busy. Retry later.")
            if (
                db.execute(
                    "SELECT count(*) FROM notes WHERE created>?",
                    (int(time.time()) - 3600,),
                ).fetchone()[0]
                >= 120
            ):
                raise Failure(429, "Hourly capture limit reached.")
            db.execute(
                "INSERT INTO notes(id,digest,body,state,created) VALUES (?,?,?,'queued',?)",
                (uid, digest, encoded, int(time.time())),
            )
        self.wake.set()
        return 201, uid

    def retry(self, uid):
        with closing(self.db()) as db, db:
            if not db.execute(
                "UPDATE notes SET state='queued',problem=NULL WHERE id=? AND state='failed'",
                (uid,),
            ).rowcount:
                raise Failure(409, "Only a failed capture can be retried.")
        self.wake.set()

    def read(self, uid, audio=False):
        with closing(self.db()) as db:
            if audio:
                row = db.execute(
                    "SELECT sound FROM notes WHERE id=?", (uid,)
                ).fetchone()
                if not row or not row[0]:
                    raise Failure(404, "No recorded reply.")
                return row[0]
            row = db.execute(
                "SELECT state,result,problem,sound IS NOT NULL AS voice FROM notes WHERE id=?",
                (uid,),
            ).fetchone()
            if not row:
                raise Failure(404, "Capture unavailable.")
            return {
                "id": uid,
                "state": row["state"],
                "voice": bool(row["voice"]),
                "problem": row["problem"],
                **json.loads(row["result"] or "{}"),
            }

    def once(self):
        with closing(self.db()) as db, db:
            db.execute("BEGIN IMMEDIATE")
            row = db.execute(
                "SELECT id,body FROM notes WHERE state='queued' ORDER BY rowid LIMIT 1"
            ).fetchone()
            if not row:
                return False
            uid = row["id"]
            db.execute("UPDATE notes SET state='working' WHERE id=?", (uid,))
        item = json.loads(row["body"])
        stage = "transcription"
        try:
            is_example = item.get("example")
            session = (
                "deck-example-" + uuid4().hex
                if is_example
                else "deck-notes-" + self.key
            )

            def invoke(s):
                return self.run(session, s, self.agent)

            if is_example:
                stage = "example"
                result = example(self.speech, invoke)
            else:
                text = item.get("text") or self.speech.transcribe(
                    base64.b64decode(item["audio"])
                )
                parent = self.read(item["parent"]) if item.get("parent") else None
                stage = "OpenClaw"
                result = general(item, text, parent, invoke)
            narrate = bool(
                self.speech.directory
                and item["voice"]
                and not TEXT_ONLY.search(result["transcript"])
            )
            with closing(self.db()) as db, db:
                db.execute(
                    "UPDATE notes SET result=?,state=? WHERE id=?",
                    (json.dumps(result), "speaking" if narrate else "done", uid),
                )
        except Exception as error:
            print(stage, "failed:", type(error).__name__, flush=True)
            with closing(self.db()) as db, db:
                db.execute(
                    "UPDATE notes SET state='failed',problem=? WHERE id=?",
                    ("Check " + stage + " on the host.", uid),
                )
            return True
        if narrate:
            try:
                audio = self.speech.speak(result["answer"])
                problem = None
            except Exception as error:
                print("Voice unavailable:", type(error).__name__, flush=True)
                audio, problem = None, "Voice unavailable. Text saved."
            with closing(self.db()) as db, db:
                db.execute(
                    "UPDATE notes SET state='done',sound=?,problem=? WHERE id=?",
                    (audio, problem, uid),
                )
        return True

    def work(self):
        while True:
            self.wake.clear()
            while self.once():
                pass
            self.wake.wait(10)
