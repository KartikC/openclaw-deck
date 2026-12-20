"""A small OpenClaw workflow for finding presents. Uses only made-up captures."""

import argparse
import hashlib
import json
import re
import subprocess
import sys
import uuid
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parent


def recordings(root=ROOT, transcribe=None):
    batch = json.loads((root / "recordings.json").read_text())
    captures = batch["captures"]
    if set(captures) != {"w1", "w2", "w3", "w4"}:
        raise ValueError("Expected three notes and a question")
    for key, capture in captures.items():
        audio = (root / "audio" / (key + ".m4a")).read_bytes()
        if hashlib.sha256(audio).hexdigest() != capture["sha256"]:
            raise ValueError("Recording mismatch")
        if transcribe is not None:
            capture["text"] = transcribe(root / "audio" / (key + ".m4a"))
    arrivals = []
    for key, status in batch["receipts"]:
        if status != (200 if key in arrivals else 201):
            raise ValueError("Unexpected upload or retry status")
        arrivals.append(key)
    if set(arrivals) != set(captures) or arrivals[-1] != "w4":
        raise ValueError("Incomplete batch")
    notes = [
        (key, captures[key]["time"], captures[key]["text"])
        for key in arrivals
        if key != "w4"
    ]
    ordered_notes = ordered(notes)
    query = captures["w4"]
    stamp = datetime.fromisoformat(query["time"])
    if (
        not query["text"].strip()
        or stamp.tzinfo is None
        or stamp <= datetime.fromisoformat(ordered_notes[-1][1])
    ):
        raise ValueError("Expected a nonempty question after the notes")
    return ordered_notes, query["text"]


def from_notes(path):
    """Optional text-only route for trying a new set of fictional notes."""
    data = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(data, dict) or set(data) != {"notes", "question"}:
        raise ValueError("Expected notes and a question")
    notes, question = data["notes"], data["question"]
    if not isinstance(notes, list) or not 1 <= len(notes) <= 12:
        raise ValueError("Use 1 to 12 short notes")
    if not isinstance(question, str) or not 1 <= len(question.strip()) <= 300:
        raise ValueError("Use a short question")
    rows = []
    for row in notes:
        if (
            not isinstance(row, dict)
            or set(row) != {"id", "time", "text"}
            or not all(isinstance(v, str) for v in row.values())
        ):
            raise ValueError("Each note needs an id, time and text")
        if (
            not re.fullmatch(r"[a-z][a-z0-9_-]{0,31}", row["id"])
            or len(row["text"]) > 500
        ):
            raise ValueError("Check the note ID and length")
        rows.append((row["id"], row["time"], row["text"]))
    return ordered(rows), question


INSTRUCTIONS = """Private synthetic demo. Use only this conversation. No tools, file access,
memory lookup, storage outside the conversation or external actions. The next
messages are timestamped gift notes, then a question. Keep track of gifts in
this session. A move can refer to a gift by its old hiding place. Resolve it
only when unique. Preserve the other gifts. If uncertain, return {"clarify":true}.
For each note reply with exactly OK. For the question reply ONLY with a JSON
array in first mention order. One record per gift, with these three fields:
{"gift":"lowercase noun copied from the first note that mentions this gift",
"place":"exact current location phrase including preposition and article, e.g. in the box",
"sources":["id of first note","id of move if moved"]}.
Quote the NEW destination starting with 'to' after a move. No markdown or extras.
"""


def ordered(feed):
    seen = {}
    for key, stamp, body in feed:
        when = datetime.fromisoformat(stamp)
        if when.tzinfo is None or not body.strip():
            raise ValueError("Missing timezone or text")
        if seen.setdefault(key, (when, body)) != (when, body):
            raise ValueError("Conflicting capture ID")
    if len({v[0] for v in seen.values()}) != len(seen):
        raise ValueError("Check the recording order")
    return [
        (key, stamp.isoformat(), body)
        for key, (stamp, body) in sorted(seen.items(), key=lambda item: item[1][0])
    ]


def cards(notes, records):
    if records == {"clarify": True}:
        raise ValueError("Which present moved? Please clarify.")
    if not isinstance(records, list) or not records:
        raise ValueError("Expected gift records")
    evidence = {k: text.lower() for k, _, text in notes}
    sequence = list(evidence)
    deck = {}
    for row in records:
        if not isinstance(row, dict) or set(row) != {"gift", "place", "sources"}:
            raise ValueError("Unexpected card format")
        gift, place, refs = row["gift"], row["place"], row["sources"]
        if not (
            isinstance(gift, str)
            and re.fullmatch("[a-z ]{1,40}", gift)
            and gift == gift.strip()
            and gift not in deck
            and isinstance(place, str)
            and re.fullmatch("[a-z ]{3,70}", place)
            and isinstance(refs, list)
            and refs
            and all(isinstance(r, str) and r in evidence for r in refs)
            and refs == [key for key in sequence if key in refs]
        ):
            raise ValueError("Invalid card or source order")
        if not (
            re.search(r"\b" + gift + r"\b", evidence[refs[0]])
            and re.search(r"\b" + place + r"\b", evidence[refs[-1]])
        ):
            raise ValueError("Unquoted item or destination")
        deck[gift] = row
    return deck


def turn(session, prompt, agent):
    cmd = [
        "openclaw",
        "agent",
        "--session-key",
        session,
        "--message-file",
        "-",
        "--timeout",
        "90",
        "--json",
    ]
    if agent:
        cmd.extend(["--agent", agent])
    run = subprocess.run(cmd, input=prompt, text=True, capture_output=True, timeout=130)
    if run.returncode:
        raise RuntimeError(
            "Agent call failed. Check OpenClaw, gateway and provider login."
        )
    result = json.loads(run.stdout)
    result = result.get("result", result)
    meta = result.get("meta", {}).get("agentMeta", {})
    print("OpenClaw", meta.get("provider", ""), meta.get("model", ""), file=sys.stderr)
    return "\n".join(p["text"] for p in result["payloads"] if p.get("text")).strip()


def ask(notes, question, invoke):
    for i, (key, stamp, text) in enumerate(notes):
        prompt = (INSTRUCTIONS if i == 0 else "") + f"Note {key} at {stamp}\n{text}"
        if invoke(prompt).strip().upper().rstrip(".") != "OK":
            raise ValueError("Note not acknowledged")
        print(stamp[11:16], key, text, file=sys.stderr)
    # No notes, locations or item names on the last turn.
    reply = invoke(question)
    return json.loads(reply.removeprefix("```json").removesuffix("```").strip())


def transcriber():
    from faster_whisper import WhisperModel

    model = WhisperModel("large-v3-turbo", device="cpu", compute_type="int8")

    def transcribe(audio):
        segments, _ = model.transcribe(str(audio), vad_filter=True)
        return " ".join(segment.text.strip() for segment in segments)

    return transcribe


def experiment(notes, scenario):
    # Only change the input. The final question stays identical.
    result = []
    for key, stamp, text in notes:
        if scenario == "swap" and key == "w1":
            text = (
                "I hid the skates in the blue suitcase and the train under the stairs."
            )
        if scenario == "unclear" and key == "w3":
            text = "I moved one of the gifts to the piano bench."
        result.append((key, stamp, text))
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--live", action="store_true", help="Send four turns to OpenClaw"
    )
    parser.add_argument("--agent", help="Configured OpenClaw agent ID")
    parser.add_argument(
        "--notes",
        type=Path,
        help="Try a new fictional JSON batch with --live. Sends note text and question to your agent.",
    )
    parser.add_argument(
        "--transcribe",
        action="store_true",
        help="Run faster-whisper on the four M4As before a live session",
    )
    parser.add_argument(
        "--scenario",
        choices=("original", "swap", "unclear"),
        default="original",
        help="Compare a recorded variation or run it again with --live",
    )
    args = parser.parse_args()
    if not args.live and (args.agent or args.transcribe or args.notes):
        parser.error("--agent, --transcribe and --notes require --live")
    if args.notes:
        if args.transcribe or args.scenario != "original":
            parser.error("--notes takes the place of the demo recordings")
        notes, question = from_notes(args.notes)
    else:
        notes, question = recordings(
            transcribe=transcriber() if args.transcribe else None
        )
        notes = experiment(notes, args.scenario)
    if args.live:
        print(
            f"Sending {len(notes)} notes and one question to OpenClaw.", file=sys.stderr
        )
        session = "capture-clawmas-" + uuid.uuid4().hex
        records = ask(notes, question, lambda prompt: turn(session, prompt, args.agent))
    else:
        print("Recorded run (offline)", file=sys.stderr)
        saved = (
            ROOT / "result.json"
            if args.scenario == "original"
            else ROOT / "checks" / (args.scenario + ".json")
        )
        records = json.loads(saved.read_text())
    if records == {"clarify": True}:
        print(json.dumps(records))
        return
    deck = cards(notes, records)
    print(json.dumps(list(deck.values()), indent=2))


if __name__ == "__main__":
    try:
        main()
    except (
        KeyError,
        OSError,
        ValueError,
        RuntimeError,
        subprocess.TimeoutExpired,
    ) as error:
        sys.exit(f"Stopped before displaying results. {error}")
