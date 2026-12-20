import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import gifts


class Gifts(unittest.TestCase):
    def setUp(self):
        self.notes, self.question = gifts.recordings()
        self.rows = json.loads((gifts.ROOT / "result.json").read_text())

    def test_receipts_and_local_clock(self):
        data = json.loads((gifts.ROOT / "recordings.json").read_text())
        self.assertEqual(
            data["receipts"],
            [["w2", 201], ["w3", 201], ["w1", 201], ["w1", 200], ["w4", 201]],
        )
        self.assertEqual([key for key, _, _ in self.notes], ["w1", "w2", "w3"])
        first, second, third = self.notes
        self.assertEqual(gifts.ordered([third, second, first, first]), self.notes)
        self.assertIn("presents", self.question)

    def test_bad_ordering(self):
        key, stamp, text = self.notes[0]
        for extra in [
            (key, stamp, text + " something else"),
            ("a", stamp, text),
            ("b", "2026-12-20T12:00", text),
            ("c", stamp, " "),
        ]:
            with self.assertRaises(ValueError):
                gifts.ordered(self.notes + [extra])

    def test_tampered_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "audio").mkdir()
            (root / "recordings.json").write_bytes(
                (gifts.ROOT / "recordings.json").read_bytes()
            )
            for f in (gifts.ROOT / "audio").glob("*.m4a"):
                (root / "audio" / f.name).write_bytes(b"bad")
            with self.assertRaisesRegex(ValueError, "mismatch"):
                gifts.recordings(root)

    def test_bad_receipt_or_early_question(self):
        original = json.loads((gifts.ROOT / "recordings.json").read_text())
        bad = json.loads(json.dumps(original))
        bad["receipts"][3][1] = 500
        with patch("gifts.json.loads", return_value=bad):
            with self.assertRaisesRegex(ValueError, "status"):
                gifts.recordings()
        original["captures"]["w4"]["time"] = original["captures"]["w2"]["time"]
        with patch("gifts.json.loads", return_value=original):
            with self.assertRaisesRegex(ValueError, "question"):
                gifts.recordings()

    def test_another_batch(self):
        notes, question = gifts.from_notes(gifts.ROOT / "another.json")
        self.assertEqual([n[0] for n in notes], ["before", "after"])
        self.assertIn("both", question)
        self.assertNotIn("whistle", notes[1][2])
        saved = json.loads((gifts.ROOT / "checks/another.json").read_text())
        deck = gifts.cards(notes, saved)
        self.assertEqual(deck["whistle"]["place"], "to the top shelf")
        self.assertEqual(deck["book"]["place"], "behind the cushions")

    def test_invalid_batch(self):
        batch = json.loads((gifts.ROOT / "another.json").read_text())
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "batch.json"
            for changes in (
                {"notes": []},
                {"question": " "},
                {"notes": batch["notes"] * 8},
                {"notes": [{"text": "bad"}]},
            ):
                path.write_text(json.dumps(batch | changes))
                with self.assertRaises(ValueError):
                    gifts.from_notes(path)

    def test_transcription_path(self):
        calls = []

        def transcribe(file):
            calls.append(file.name)
            return "Test " + file.stem

        notes, question = gifts.recordings(transcribe=transcribe)
        self.assertEqual(question, "Test w4")
        self.assertEqual([n[2] for n in notes], ["Test w1", "Test w2", "Test w3"])
        self.assertEqual(len(calls), 4)

    def test_no_hidden_answer_in_final_turn(self):
        prompts = []

        def respond(prompt):
            prompts.append(prompt)
            return "OK" if len(prompts) < 4 else json.dumps(self.rows)

        self.assertEqual(gifts.ask(self.notes, self.question, respond), self.rows)
        self.assertEqual(len(prompts), 4)
        self.assertEqual(prompts[-1], self.question)
        self.assertNotIn("train", prompts[-1])
        self.assertNotIn("piano", prompts[-1])
        self.assertNotIn("train", prompts[2])

    def test_stop_on_failed_turn(self):
        with self.assertRaises(ValueError):
            gifts.ask(self.notes, self.question, lambda _: "Service unavailable")

    def test_cli_uses_stdin_and_no_delivery(self):
        with patch("gifts.subprocess.run") as run:
            run.return_value.returncode = 0
            run.return_value.stdout = '{"result":{"payloads":[{"text":"OK"}]}}'
            self.assertEqual(gifts.turn("capture-test", "hi", "demo"), "OK")
            cmd = run.call_args.args[0]
            self.assertNotIn("--deliver", cmd)
            self.assertIn("capture-test", cmd)
            self.assertEqual(run.call_args.kwargs["input"], "hi")

    def test_moves_only_one_gift(self):
        result = gifts.cards(self.notes, self.rows)
        self.assertEqual(
            {k: v["place"] for k, v in result.items()},
            {
                "train": "to the piano bench",
                "skates": "under the stairs",
                "drum": "in the linen closet",
            },
        )
        self.assertEqual(result["train"]["sources"], ["w1", "w3"])

    def test_changed_input_changes_inference(self):
        rows = json.loads((gifts.ROOT / "checks/swap.json").read_text())
        result = gifts.cards(gifts.experiment(self.notes, "swap"), rows)
        self.assertEqual(result["skates"]["place"], "to the piano bench")
        self.assertEqual(result["train"]["place"], "under the stairs")
        self.assertEqual(result["drum"]["place"], "in the linen closet")

    def test_uncertainty_has_no_card(self):
        result = json.loads((gifts.ROOT / "checks/unclear.json").read_text())
        self.assertEqual(result, {"clarify": True})
        with self.assertRaisesRegex(ValueError, "clarify"):
            gifts.cards(gifts.experiment(self.notes, "unclear"), result)

    def test_rejects_unknown_or_reversed_sources_and_unquoted_text(self):
        train = self.rows[0]
        for refs in (
            ["w4"],
            ["w1", "w2"],
            ["w3", "w1"],
            ["w1", "w1", "w3"],
            [],
            ["w1", "bad"],
        ):
            with self.assertRaises(ValueError):
                gifts.cards(self.notes, [dict(train, sources=refs)])
        for change in (
            dict(place="in the garden"),
            dict(gift="scooter"),
            dict(extra="x"),
        ):
            with self.assertRaises(ValueError):
                gifts.cards(self.notes, [dict(train, **change)])
        with self.assertRaises(ValueError):
            gifts.cards(self.notes, [train, train])


if __name__ == "__main__":
    unittest.main()
