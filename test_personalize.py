"""Personal naming must never change an installed app's identity."""

import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace
from unittest.mock import patch

from bridge import server
from personalize import agent_name, deck_title, personalize


class Branding(unittest.TestCase):
    def test_identity_order(self):
        entry = dict(id="helper", name="Helper", identityName="Holly")
        self.assertEqual(agent_name(entry), "Holly")
        self.assertEqual(agent_name(entry, "Robin"), "Robin")
        self.assertEqual(
            agent_name(dict(id="main", identityName="🌲", name="Pine")), "Pine"
        )
        self.assertIsNone(agent_name(dict(id="main")))
        self.assertIsNone(agent_name(dict(id="default")))

    def test_unicode_names(self):
        for who in ["Holly", "Renée", "梅", "Mira-2", "O’Malley", "நிலா"]:
            self.assertEqual(deck_title(who), who + "’s Deck")
        self.assertEqual(deck_title("Deck"), "Deck")
        self.assertEqual(deck_title("Holly’s Deck"), "Holly’s Deck")

    def test_identifier_is_stable(self):
        with TemporaryDirectory() as temp:
            root = Path(temp)
            title, first = personalize("Holly", directory=root)
            self.assertEqual(title, "Holly’s Deck")
            self.assertEqual(first, personalize("Robin", directory=root)[1])
            self.assertNotEqual(
                first, personalize("April", "org.example.Deck", root)[1]
            )
            self.assertEqual(
                (root / "Deck.local.xcconfig").read_text(),
                "DECK_DISPLAY_NAME = April’s Deck\nDECK_PHONE_ID = org.example.Deck\n",
            )

    def test_preserve_existing_settings(self):
        with TemporaryDirectory() as temp:
            root = Path(temp)
            custom = root / "Deck.local.xcconfig"
            custom.write_text("MY_SETTING = 1\n")
            with self.assertRaises(ValueError):
                personalize("Holly", directory=root)
            self.assertEqual(custom.read_text(), "MY_SETTING = 1\n")

    def test_unsafe_strings(self):
        for name in [
            "",
            "Holly\nTARGET = changed",
            "Holly//",
            "$(PATH)",
            "#include",
            "a" * 41,
        ]:
            with self.assertRaises(ValueError):
                deck_title(name)
        with TemporaryDirectory() as tmp:
            for bundle in ["invalid", "a.1.2 x", "a.b.watchkitapp", "a.b.c\nD=E"]:
                with self.assertRaises(ValueError):
                    personalize("Holly", bundle, Path(tmp))

    def test_doctor_reads_identity(self):
        options = SimpleNamespace(
            agent="deck",
            name=None,
            login="pat@example.com",
            https_port=15443,
            port=17890,
        )
        output = [
            '{"BackendState":"Running","Self":{"DNSName":"lab.example.ts.net."}}',
            "{}",
            "--agent --message-file --session-key --json",
            '[{"id":"deck","identityName":"Holly"}]',
        ]
        with (
            patch("bridge.server.shutil.which", return_value=True),
            patch("bridge.server.socket.socket"),
            patch("bridge.server.cmd", side_effect=output),
        ):
            self.assertEqual(
                server.inspect(options),
                ("lab.example.ts.net:15443", "pat@example.com", "Holly"),
            )
