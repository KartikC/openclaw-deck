# Where’s the train?

I told my Watch where I hid three presents. Then I moved the one in the suitcase without saying what it was.

[Watch the 47-second film](https://kartikc.github.io/kaveri-gifts/) · [See the 35-second test run](https://kartikc.github.io/kaveri-gifts/#run)

[![Santa and Alice with Kaveri Capture on the Watch and open Duo](cover.jpg)](https://kartikc.github.io/kaveri-gifts/)

## Run it

Use Python 3.11 or later. After cloning, these checks use the recorded runs and need no login, phone, model or network.

```sh
git clone https://github.com/KartikC/kaveri-gifts.git
cd kaveri-gifts
python3 gifts.py
python3 gifts.py --scenario swap
python3 gifts.py --scenario unclear
python3 -m unittest -v
```

For fresh inference, use [OpenClaw](https://docs.openclaw.ai/) with an authenticated model. I tested OpenClaw 2026.12.10 with OpenAI GPT-6.2 Sol. Check that `openclaw agent --help` includes `--session-key` and `--message-file`. The original scenario and its two variations each use a new session and four agent calls. Provider charges and your usual session retention settings apply.

```sh
python3 gifts.py --live
python3 gifts.py --live --scenario swap
python3 gifts.py --live --scenario unclear
```

Add `--agent <id>` to choose a configured agent. Use a test agent with no delivery channels or tools. The script passes prompts over stdin, asks the agent to use only the conversation, and never sets `--deliver`. A fresh session separates conversation history. It does not change the permissions or memory configuration of your agent. Use the included fictional notes.

To try another example, run `python3 gifts.py --live --notes another.json`. The [two notes](another.json) are out of order. In [my run](checks/another.json), the whistle moved from the boots to the top shelf. The book stayed behind the cushions.

You can copy that file and change the gifts. Use short English nouns, distinct IDs, timestamps with time zones and a final question. For moves, include the old hiding place and use “to” before the new one. This small example accepts up to 12 notes, with plain letters and spaces for the returned gifts and locations. It makes one call per unique note plus one for the question. Use fictional data only. The text goes to your configured model provider and the script prints each note to the terminal.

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

The Watch test build saved [four generated recordings](audio/) with the app’s journal and prepared its normal upload bodies. A test harness submitted those bodies to the Watch endpoint of an isolated Kaveri relay. I sent the drum note and the correction first, then sent the earliest recording twice. [The receipts](recordings.json) show HTTP 201 for the original and 200 for its retry. The final upload was the question. Short labels w1 through w4 replace the capture IDs here.

[The Python code](gifts.py) checks each recording against its digest, removes retries by ID and orders this batch by recording time. It stops on conflicting IDs or ambiguous timestamps. Each note is one turn in the same OpenClaw session. The only text sent on turn four is “Oh dear, where did we hide the presents?”

OpenClaw keeps the earlier context, matches the suitcase to the gift, applies the move and returns source IDs with the new locations. The script checks the cited words and source order. These checks can catch invented phrases. They cannot prove the model made the right inference. That’s why I tried the other two runs.

## What’s included

I built the gift workflow, source-linked [SwiftUI card](GiftFace.swift), toy illustrations, tests and films for the December 2026 OpenClaw challenge. The Apple Watch and iPhone apps, their storage, the open Duo card layout and the private relay already existed. They stay private.

The film uses the real simulator screens. A test build accepted audio files instead of microphone input. A script transferred the Watch bodies to the relay, passed its transcripts to the challenge code and loaded the resulting JSON into the Duo test build. The card turns were scripted. Both voices use one test account. The film compresses time and adds a spoken readback. This tests the workflow in stages, without a physical Watch, live radio handoff or household data.

To reuse the SwiftUI view on iOS, render the [illustrations](art/) with librsvg as I did for the simulator. Drag the three PNGs into your asset catalog as toy-train, toy-skates and toy-drum.

```sh
for item in train skates drum; do
    rsvg-convert -w 1080 "art/$item.svg" -o "toy-$item.png"
done
```

Decode the output as `[Gift]` and the `captures` field of recordings.json as `[String: GiftDeck.Note]`. Format each note’s ISO time in your chosen time zone before passing the note map and a gift to `GiftFace`. The public repro runs without Xcode.

## Credits

- [OpenClaw](https://github.com/openclaw/openclaw) and OpenAI GPT-6.2 Sol supplied the recorded agent responses. Codex helped with code, animation and writing.
- [Qwen3-TTS VoiceDesign](https://huggingface.co/Qwen/Qwen3-TTS-12Hz-1.7B-VoiceDesign) via [MLX Audio](https://github.com/Blaizzy/mlx-audio) generated the voices. [faster-whisper](https://github.com/SYSTRAN/faster-whisper) transcribed the inputs.
- Apple Simulator, [Blender](https://www.blender.org/), Python, NumPy, SciPy, OpenCV, Pillow, librsvg and [FFmpeg](https://ffmpeg.org/) for the recordings, original low-poly scenes, score, compositing and encoding.
- The [MIT license](LICENSE) covers the source code and original SVG illustrations. Videos, screenshots, recordings and cover art are for viewing and testing the demo. No private app source, model weights or provider credentials are included.
