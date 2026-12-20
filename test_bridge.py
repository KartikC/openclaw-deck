"""Run without network, third-party imports, model calls or audio playback."""

import base64
import hashlib
import json
import unittest
from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
from io import BytesIO
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace
from unittest.mock import Mock, patch
from uuid import uuid4

import gifts
from bridge import engine, server
from bridge.voice import Speech, spoken_text


def new_id():
    return str(uuid4())


LOGIN = "pat@example.com"
HOST = "workbench.example.ts.net"
AUTHORITY = HOST + ":15443"
ORIGINAL = (gifts.ROOT / "audio" / "w4.m4a").read_bytes()


class TestBridge(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.directory = Path(tmp.name) / "notes"
        self.speech = Mock(name="voice")
        self.speech.name = "small"
        self.speech.directory = self.directory
        self.speech.transcribe.return_value = "Where did I put the train?"
        self.speech.speak.return_value = b"sample-audio"
        self.turn = Mock(return_value="Train\nIn the piano bench.")
        self.book = self.open()
        self.api = server.API(self.book, LOGIN, AUTHORITY)

    def open(self, user=LOGIN, agent="test"):
        return engine.Journal(self.directory, user, agent, self.speech, run=self.turn)

    def note(self, **kw):
        return (
            dict(
                id=new_id(),
                bridge=self.book.key,
                source="phone",
                when="2026-12-20T12:00:00-05:00",
                voice=True,
            )
            | kw
        )

    def request(self, path="/v1/info", body=None, **changes):
        data = json.dumps(body).encode() if body is not None else b""
        env = {
            "REMOTE_ADDR": "127.0.0.1",
            "HTTP_TAILSCALE_USER_LOGIN": LOGIN.upper(),
            "HTTP_HOST": AUTHORITY,
            "HTTP_X_DECK_CLIENT": "1",
            "HTTP_X_DECK_NOTEBOOK": self.book.key,
            "REQUEST_METHOD": "POST" if data else "GET",
            "PATH_INFO": path,
            "CONTENT_LENGTH": str(len(data)),
            "CONTENT_TYPE": "application/json",
            "wsgi.input": BytesIO(data),
        } | changes
        start = Mock()
        result = self.api(env, start)
        code, headers = start.call_args.args
        self.assertEqual(dict(headers)["Cache-Control"], "no-store")
        return int(code.split()[0]), b"".join(result)

    def test_serve_identity(self):
        state = dict(
            BackendState="Running",
            Self={"DNSName": HOST + ".", "UserID": 12},
            User={"12": {"LoginName": LOGIN.upper()}},
        )
        self.assertEqual(server.identity(state), (HOST, LOGIN))
        state["Self"]["Tags"] = ["tag:server"]
        with self.assertRaises(ValueError):
            server.identity(state)
        self.assertEqual(server.identity(state, LOGIN), (HOST, LOGIN))
        for broken in ["foo.net", "box.ts.net.example.org", "127.0.0.1", "box.ts.net"]:
            state["Self"]["DNSName"] = broken
            with self.assertRaises(ValueError):
                server.identity(state, LOGIN)

    def test_leave_other_routes_alone(self):
        existing = {
            "Web": {HOST + ":443": {}},
            "TCP": {"443": {}},
            "Foreground": {"dev": {"TCP": {"15443": {}}}},
            "Services": {"svc:my-app": {"Web": {HOST + ":15444": {}}}},
        }
        server.available(existing, 16443)
        for port in [443, 15443, 15444]:
            with self.assertRaises(ValueError):
                server.available(existing, port)

    def test_published_reply(self):
        proof = json.loads((gifts.ROOT / "checks" / "watch.json").read_text())
        sound = (gifts.ROOT / "audio" / "reply.m4a").read_bytes()
        self.assertEqual(len(sound), proof["bytes"])
        self.assertEqual(hashlib.sha256(sound).hexdigest(), proof["audioSHA256"])
        for place in ("piano bench", "under the stairs", "linen closet"):
            self.assertIn(place, proof["answer"])

    def test_private_origin_and_host(self):
        status, data = self.request(HTTP_X_DECK_NOTEBOOK="")
        self.assertEqual(status, 200)
        self.assertEqual(
            json.loads(data),
            dict(version=1, bridge=self.book.key, speech=True, voice=True),
        )
        for headers in [
            dict(HTTP_TAILSCALE_USER_LOGIN=""),
            dict(HTTP_TAILSCALE_USER_LOGIN="someone@example.com"),
            dict(HTTP_HOST="localhost"),
            dict(HTTP_X_DECK_CLIENT=""),
            dict(HTTP_ORIGIN="https://example.com"),
            dict(QUERY_STRING="login=pat"),
            dict(REMOTE_ADDR="192.0.2.4"),
        ]:
            self.assertEqual(self.request(**headers)[0], 403)
        self.assertEqual(
            self.request(
                "/v1/captures", self.note(text="x"), HTTP_X_DECK_NOTEBOOK=new_id()
            )[0],
            409,
        )

    def test_bad_input(self):
        for bad in [
            dict(text=" "),
            dict(text="x" * 5001),
            dict(text="a\x00"),
            dict(text="x", voice="false"),
            dict(text="x", source="web"),
            dict(text="x", when="2026-12-20"),
            dict(text="x", id="a"),
            dict(text="x", agent="other"),
            dict(text="x", audio="x"),
            dict(audio="bad"),
            dict(example=False),
            dict(example=True, parent=new_id()),
            dict(text="x", audio=None),
            dict(text="x", example=False),
            dict(text="x", when=""),
            dict(text="x", id=None),
            dict(text="x", bridge="x"),
            dict(text="x", parent=1),
        ]:
            with self.subTest(bad=list(bad)):
                self.assertEqual(self.request("/v1/captures", self.note(**bad))[0], 400)
        for env, code in [
            ({"CONTENT_TYPE": "text/plain"}, 415),
            ({"CONTENT_LENGTH": str(engine.MAX_BODY + 1)}, 413),
            ({"wsgi.input": BytesIO(b"{")}, 400),
        ]:
            self.assertEqual(
                self.request("/v1/captures", self.note(text="x"), **env)[0], code
            )
        self.assertFalse(self.book.once())

    def test_watch_round_trip(self):
        note = self.note(source="watch", audio=base64.b64encode(ORIGINAL).decode())
        path = "/v1/captures/" + note["id"]
        self.assertEqual(self.request("/v1/captures", note)[0], 201)
        self.assertEqual(self.request("/v1/captures", note)[0], 200)
        self.assertEqual(self.request(path + "/audio")[0], 404)
        self.turn.assert_not_called()
        # A new process can resume queued input from SQLite.
        self.book = self.open()
        self.assertTrue(self.book.once())
        self.assertFalse(self.book.once())
        self.speech.transcribe.assert_called_once_with(ORIGINAL)
        self.turn.assert_called_once()
        self.speech.speak.assert_called_once_with("In the piano bench.")
        self.assertEqual(self.request(path + "/audio"), (200, b"sample-audio"))
        result = json.loads(self.request(path)[1])
        self.assertEqual(result["id"], note["id"])
        self.assertEqual(result["state"], "done")
        self.assertTrue(result["voice"])
        self.assertNotIn("audio", result)
        self.assertNotIn("bridge", result)
        self.assertEqual(self.request(path + "/retry", {})[0], 409)

    def test_idempotence_and_conflict(self):
        note = self.note(text="train")
        with ThreadPoolExecutor(max_workers=5) as pool:
            statuses = [s for s, _ in pool.map(self.book.add, [note] * 10)]
        self.assertEqual(statuses.count(201), 1)
        self.assertEqual(statuses.count(200), 9)
        self.assertEqual(self.book.add(note | {"when": "2026-12-20T17:00:00Z"})[0], 200)
        for changed in [dict(text="skates"), dict(voice=False), dict(source="watch")]:
            self.assertEqual(self.request("/v1/captures", note | changed)[0], 409)
        self.book.once()
        self.turn.assert_called_once()
        self.assertFalse(self.book.once())

    def test_replies_and_session(self):
        parent = self.note(text="I moved the train into the bench.")
        self.book.add(parent)
        child = self.note(text="Where? Text only.", parent=parent["id"])
        self.assertEqual(self.request("/v1/captures", child)[0], 409)
        self.book.once()
        self.book.add(child)
        self.book.once()
        first, second = self.turn.call_args_list
        self.assertEqual(first.args[0], second.args[0])
        self.assertIn("reply_to", second.args[1])
        self.assertIn(parent["text"], second.args[1])
        self.assertIn("In the piano bench.", second.args[1])
        self.speech.speak.assert_called_once()
        self.assertFalse(self.book.read(child["id"])["voice"])

    def test_skip_and_degrade_voice(self):
        for phrase in [
            "Text only, please.",
            "No audio.",
            "No voice.",
            "Don't speak.",
            "Do not read aloud.",
        ]:
            self.book.add(self.note(text=phrase))
            self.book.once()
        self.book.add(self.note(text="test", voice=False))
        self.book.once()
        self.speech.speak.assert_not_called()
        self.speech.speak.side_effect = RuntimeError("do not echo this")
        _, uid = self.book.add(self.note(text="test"))
        self.book.once()
        row = self.book.read(uid)
        self.assertEqual(row["answer"], "In the piano bench.")
        self.assertEqual(row["state"], "done")
        self.assertFalse(row["voice"])
        self.assertNotIn("do not echo", row["problem"])

    def test_text_host(self):
        self.book.speech = Speech(None, None)
        self.assertFalse(self.book.info()["speech"])
        self.assertFalse(self.book.info()["voice"])
        self.assertEqual(
            self.request(
                "/v1/captures", self.note(audio=base64.b64encode(ORIGINAL).decode())
            )[0],
            422,
        )
        self.book.add(self.note(text="Where?"))
        self.assertTrue(self.book.once())
        self.turn.assert_called_once()

    def test_gift_inputs_have_distinct_sessions(self):
        captures = json.loads((gifts.ROOT / "recordings.json").read_text())["captures"]
        texts = [captures[f"w{i}"]["text"] for i in (1, 2, 3, 4)]
        by_audio = {
            (gifts.ROOT / "audio" / (key + ".m4a")).read_bytes(): note["text"]
            for key, note in captures.items()
        }
        self.speech.transcribe.side_effect = by_audio.__getitem__
        rows = (gifts.ROOT / "result.json").read_text()
        self.turn.side_effect = ["OK", "OK", "OK", rows] * 2
        for _ in range(2):
            _, uid = self.book.add(self.note(example=True))
            self.book.once()
            reply = self.book.read(uid)
            self.assertEqual(reply["deck"]["results"], json.loads(rows))
            self.assertEqual(reply["transcript"], texts[-1])
            self.assertIn("piano bench", reply["answer"])
        calls = self.turn.call_args_list
        self.assertTrue(all(c.args[0] == calls[0].args[0] for c in calls[:4]))
        self.assertNotEqual(calls[0].args[0], calls[4].args[0])
        self.assertEqual(calls[3].args[1], texts[-1])
        self.assertEqual(self.speech.transcribe.call_count, 8)

    def test_separate_users_and_agents(self):
        self.assertEqual(self.open(LOGIN.upper()).key, self.book.key)
        with self.assertRaises(ValueError):
            self.open("other@example.com")
        with self.assertRaises(ValueError):
            self.open(LOGIN, "different")
        self.directory.chmod(0o755)
        with self.assertRaises(ValueError):
            self.open()

    def test_failed_turn_needs_explicit_retry(self):
        self.turn.side_effect = [ValueError("private"), "Answer\nYes."]
        _, uid = self.book.add(self.note(text="Is that it?"))
        self.book.once()
        self.assertEqual(self.book.read(uid)["state"], "failed")
        self.assertFalse(self.book.once())
        self.assertNotIn("private", str(self.book.read(uid)))
        self.assertEqual(self.request("/v1/captures/" + uid + "/retry", {})[0], 202)
        self.book.once()
        self.assertEqual(self.book.read(uid)["answer"], "Yes.")

    def test_crash_does_not_repeat_an_agent_call(self):
        _, uid = self.book.add(self.note(text="Were you there?"))
        with closing(self.book.db()) as db, db:
            db.execute("UPDATE notes SET state='working'")
        reloaded = self.open()
        self.assertFalse(reloaded.once())
        self.assertEqual(reloaded.read(uid)["state"], "failed")
        self.turn.assert_not_called()

    def test_spoken_copy(self):
        self.assertEqual(
            spoken_text("• Green bag\n• Red door!"), "Green bag. Red door!"
        )
        self.assertEqual(spoken_text("First line.\nSecond?"), "First line. Second?")
        self.assertEqual(spoken_text("See https://example.com/secret"), "See link.")
        with self.assertRaises(ValueError):
            spoken_text("\n")

    def test_command_uses_stdin(self):
        data = json.dumps({"result": {"payloads": [{"text": "OK"}]}})
        with patch(
            "bridge.engine.subprocess.run", return_value=SimpleNamespace(stdout=data)
        ) as run:
            self.assertEqual(engine.turn("example", "private note", "test"), "OK")
        args = run.call_args.args[0]
        self.assertNotIn("--deliver", args)
        self.assertNotIn("private note", args)
        self.assertEqual(args[args.index("--message-file") + 1], "-")
        self.assertEqual(run.call_args.kwargs["input"], "private note")


if __name__ == "__main__":
    unittest.main()
