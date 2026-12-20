# Deck for OpenClaw

I like being able to tell my Watch where I put something while I’m standing there with it. I also really like flipping through cards on an open iPhone Duo. I put both into Deck.

[Download the iPhone and Watch project](https://github.com/KartikC/openclaw-deck/releases/download/v1.0.0/Deck-1.0.0.zip) · [Setup guide](native/README.md) · Made by [Kartik Sathappan](https://x.com/sathaxe)

[![Where’s the train? Santa and Alice with the Watch and open Duo](cover.jpg)](https://kartikc.github.io/openclaw-deck/)

[Christmas film · 47s](https://kartikc.github.io/openclaw-deck/) · [Watch to phone · 26s](https://kartikc.github.io/openclaw-deck/#watch) · [Retry test · 35s](https://kartikc.github.io/openclaw-deck/#run)

## Use your own OpenClaw

The ZIP contains an Xcode project, a Python bridge, a [setup skill](skills/deck/SKILL.md) and four generated voice clips. The sample cards work offline. For your own notes, connect your iPhone and your OpenClaw host to the same tailnet. The Watch uses the paired iPhone.

Give your OpenClaw this message in a private chat.

> Set up Deck for my iPhone and Apple Watch. Get v1.0.0 from https://github.com/KartikC/openclaw-deck and follow skills/deck/SKILL.md. Use my OpenClaw agent’s name for the apps. Set up Whisper and Piper locally. Keep it private to my Tailscale login. Check with me before changing my OpenClaw config. Test it, then give me the private HTTPS address, the Mac command to name the apps and the command to restart the bridge.

Use the [Mac instructions](native/README.md#on-the-mac) to sign and run both apps. I used the name Holly for the example.

[![Holly’s Deck running on the open Duo](native/screens/duo.jpg)](native/README.md)

## Where’s the train?

Santa hides a train in a suitcase. Alice needs the suitcase, so she moves “the gift in there.” She never says “train.” [See what happens](https://kartikc.github.io/openclaw-deck/#clues) if you change the gift or take out the clue.

## Run it

Use Python 3.11 or later. After cloning, these checks use the recorded runs and need no login, phone, model or network.

```sh
git clone https://github.com/KartikC/openclaw-deck.git
cd openclaw-deck
python3 gifts.py
python3 gifts.py --scenario swap
python3 gifts.py --scenario unclear
python3 -m unittest -v
```

To run it again with your model, use [OpenClaw](https://docs.openclaw.ai/) with an authenticated model. I tested OpenClaw 2026.12.10 with OpenAI GPT-6.2 Sol. Check that `openclaw agent --help` includes `--session-key` and `--message-file`. The original scenario and its two variations each use a new session and four agent calls. Provider charges and your usual session retention settings apply.

```sh
python3 gifts.py --live
python3 gifts.py --live --scenario swap
python3 gifts.py --live --scenario unclear
```

Add `--agent <id>` to choose a configured agent. Choose a dedicated test agent with no delivery channels or access to personal data. The script passes prompts over stdin, asks the agent to use only the conversation, and never sets `--deliver`. A new session has separate conversation history and the same agent permissions and memory settings. Use the included fictional notes.

To try another example, run `python3 gifts.py --live --notes another.json`. The [two notes](another.json) are out of order. In [my run](checks/another.json), the whistle moved from the boots to the top shelf. The book stayed behind the cushions.

You can copy that file and change the gifts. Use short English nouns, distinct IDs, timestamps with time zones and a final question. For moves, name the old hiding place and use “to” before the new one. This small example accepts up to 12 notes, with plain letters and spaces for the returned gifts and locations. It makes one call per unique note plus one for the question. Use fictional data only. The text goes to your configured model provider and the script prints each note to the terminal.

To start from audio, install the optional transcriber in a virtual environment. The first run downloads Whisper large-v3-turbo. The four M4A files are transcribed locally and only the resulting text is sent to OpenClaw.

```sh
python3 -m venv .venv
.venv/bin/python -m pip install faster-whisper==1.2.1
.venv/bin/python gifts.py --live --transcribe
```

## What to look for

| Run | Changed input | What OpenClaw returned in my test |
| --- | --- | --- |
| [Original](result.json) | Alice moved “the gift in there” after talking about the suitcase. | Train in the piano bench. Skates under the stairs. Drum in the linen closet. |
| [Swap](checks/swap.json) | Put the skates in the suitcase instead. | The skates moved. The train stayed under the stairs. |
| [Unclear](checks/unclear.json) | Alice moved “one of the gifts” without mentioning a location it came from. | A request for clarification. No location cards. |

The variations edit one transcript in memory. The audio files stay the same. The page compares saved runs. The CLI flag `--live` runs the agent again, so answers can vary.

## Where OpenClaw fits

The Watch test build saved [four generated recordings](audio/) with the app’s journal and prepared its normal upload bodies. A test harness submitted those bodies to the Watch endpoint of an isolated copy of my relay. I sent the drum note and the correction first, then sent the earliest recording twice. [The receipts](recordings.json) show HTTP 201 for the original and 200 for its retry. The final upload was the question. Short labels w1 through w4 replace the capture IDs here.

[The Python code](gifts.py) checks each recording against its digest, removes retries by ID and orders this batch by recording time. It stops on conflicting IDs or ambiguous timestamps. Each note is one turn in the same OpenClaw session. The only text sent on turn four is “Oh dear, where did we hide the presents?”

OpenClaw keeps the earlier context, matches the suitcase to the gift, applies the move and returns source IDs with the new locations. The script checks the quoted words and source order. An agent could still pick the wrong gift. That’s why I switched the gifts and tried the same correction again.

## What I checked

**The movie and the retry test.** I used my existing apps in Apple’s simulators. The Watch test build took files as microphone input. A script transferred the saved requests, handed the transcripts to OpenClaw and loaded the returned cards into the Duo. I scripted the card turns and added the spoken readback in the edit. The two characters share a test account.

**The downloadable apps.** I sent the first three audio files from the iPhone simulator and the question from the paired Watch simulator. WatchConnectivity took the question to the phone. The phone used private HTTPS to reach the bridge on a Linux machine with OpenClaw. I checked the [answer](checks/watch.json) and the [60,056-byte audio file](audio/reply.m4a) on both simulators against the host copy. The 26-second clip uses that actual reply. I shortened the waits and reopened the saved Watch answer after adjusting the type size.

I also ran **Try Santa’s notes** on the open Duo. That button starts a separate four-turn conversation on the host. Everyday voice and text captures share the normal notebook conversation. I turned the bridge off, saved a note, relaunched the app and brought the bridge back. The host stored one copy with the original ID.

I tested the simulator pair and the Linux bridge. A physical pair still needs a check for recording, playback and background transfers.

## What I built for the challenge

I already had a private voice capture app, an Apple Watch app, a relay and the Duo card layout. For this challenge I built the gift workflow, the illustrated [SwiftUI card](GiftFace.swift), the three demos and a public edition that works with someone else’s OpenClaw. Deck shares the Watch record control and the card layout with my own apps. The bridge, local notebook, host setup and pairing code here belong to Deck. The private relay stays separate.

## Credits

- [Kartik Sathappan](https://x.com/sathaxe) created Deck. I used Codex for implementation, testing, making the films and writing.
- I ran [OpenClaw](https://github.com/openclaw/openclaw) with OpenAI GPT-6.2 Sol. You can use your own configured model.
- [Qwen3-TTS VoiceDesign](https://huggingface.co/Qwen/Qwen3-TTS-12Hz-1.7B-VoiceDesign) through [MLX Audio](https://github.com/Blaizzy/mlx-audio) for the Christmas voices. [faster-whisper](https://github.com/SYSTRAN/faster-whisper) for transcription. [Piper](https://github.com/OHF-Voice/piper1-gpl) with [LJ Speech](https://huggingface.co/rhasspy/piper-voices/blob/main/en/en_US/ljspeech/medium/MODEL_CARD) for replies in Deck.
- SwiftUI, WatchConnectivity, Apple Simulator, XcodeGen, [Tailscale Serve](https://tailscale.com/docs/features/tailscale-serve), Python, Waitress and SQLite for the apps and bridge.
- [Blender](https://www.blender.org/), NumPy, SciPy, OpenCV, Pillow, librsvg and [FFmpeg](https://ffmpeg.org/) for the original scenes, score, compositing and encoding.
- The [MIT license](LICENSE) covers the source, documentation, illustrations, app icons and four voice fixtures for the apps. The films, cover, screenshots and recorded reply are for viewing and testing. Dependencies and downloaded models keep their own licenses. This repository contains no model weights or service credentials.
