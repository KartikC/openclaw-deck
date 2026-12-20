"""Give both targets the same Home Screen name before signing in Xcode."""

import argparse
import re
import unicodedata
import uuid
from pathlib import Path

FOLDER = Path(__file__).resolve().parent / "native"
ID = re.compile(r"[A-Za-z][A-Za-z0-9-]*(?:\.[A-Za-z0-9][A-Za-z0-9-]*){2,}")


def deck_title(name):
    name = unicodedata.normalize("NFC", name).strip()
    if (
        not 1 <= len(name) <= 40
        or not name[0].isalnum()
        or not all(
            c.isalnum() or unicodedata.category(c).startswith("M") or c in " ’'-"
            for c in name
        )
    ):
        raise ValueError(
            "Use a short agent name with letters, numbers, spaces, hyphens or apostrophes."
        )
    if name.casefold() == "deck" or name.casefold().endswith(" deck"):
        return name
    return name + "’s Deck"


def agent_name(record, override=None):
    if override is not None:
        deck_title(override)
        return override.strip()
    for key in ("identityName", "name", "id"):
        candidate = record.get(key)
        if not isinstance(candidate, str) or candidate.lower() in (
            "main",
            "default",
            "assistant",
        ):
            continue
        try:
            deck_title(candidate)
        except ValueError:
            continue
        return candidate.strip()
    return None


def personalize(name, bundle=None, directory=FOLDER):
    label = deck_title(name) if name else "Deck"
    target = directory / "Deck.local.xcconfig"
    if target.is_symlink():
        raise ValueError("Choose a local config file.")
    if target.exists():
        lines = target.read_text(encoding="utf-8").splitlines()
        if (
            len(lines) != 2
            or not lines[0].startswith("DECK_DISPLAY_NAME = ")
            or not lines[1].startswith("DECK_PHONE_ID = ")
        ):
            raise ValueError(
                "Keep your custom settings. Edit Deck.local.xcconfig by hand."
            )
        if not bundle:
            bundle = lines[1].split(" = ", 1)[1]
    if not bundle:
        bundle = "app.deck.d" + uuid.uuid4().hex[:16]
    if (
        not ID.fullmatch(bundle)
        or len(bundle) > 160
        or bundle.lower().endswith(".watchkitapp")
    ):
        raise ValueError("Provide the iPhone bundle ID, e.g. org.example.Deck.")
    target.write_text(
        f"DECK_DISPLAY_NAME = {label}\nDECK_PHONE_ID = {bundle}\n", encoding="utf-8"
    )
    return label, bundle


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--name", help="Your agent's name. Omit for Deck.")
    parser.add_argument(
        "--bundle-id",
        help="A unique iPhone ID. By default generate one once, then reuse it.",
    )
    args = parser.parse_args()
    try:
        label, identifier = personalize(args.name, args.bundle_id)
    except ValueError as exc:
        parser.error(str(exc))
    print(f"{label} · {identifier}")
    print("Open native/Deck.xcodeproj. Select your team for Deck and DeckWatch.")
