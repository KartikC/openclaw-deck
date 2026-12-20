# Deck on your iPhone and Apple Watch

[Download Deck 1.0.0](https://github.com/KartikC/openclaw-deck/releases/download/v1.0.0/Deck-1.0.0.zip) · [See the paired simulators](https://kartikc.github.io/openclaw-deck/#watch) · Made by [Kartik Sathappan](https://x.com/sathaxe)

If your agent is called Holly, both apps can be called **Holly’s Deck**. The Watch saves a voice note. The iPhone passes it to your own OpenClaw, keeps the original and brings back the answer. You can listen to it on either device. On an open iPhone Duo the cards fan out. On a smaller phone you see one at a time.

![The live result on an open Duo. Holly’s Deck shows the train, the drum and the skates.](screens/duo.jpg)

## Just want to see the cards?

Unzip the download on a Mac. Keep the whole folder together. Open `native/Deck.xcodeproj` in Xcode and run **Deck** on an iPhone simulator. It opens with three sample cards. Swipe, use the arrows, or tap **Earlier recording** on the train. That example works offline.

## Give this to your OpenClaw

Send this privately to the agent that can set things up on your host. It will need permission to run commands there.

> Set up Deck for my iPhone and Apple Watch. Get v1.0.0 from https://github.com/KartikC/openclaw-deck and follow skills/deck/SKILL.md. Use my OpenClaw agent’s name for the apps. Set up Whisper and Piper locally. Keep it private to my Tailscale login. Check with me before changing my OpenClaw config. Test it, then give me the private HTTPS address, the Mac command to name the apps and the command to restart the bridge.

The [setup skill](../skills/deck/SKILL.md) ships in the ZIP. It can also be copied into a trusted setup agent’s workspace under `skills/deck/`. Reading the file once is enough for setup. You can skip installing a skill permanently.

## On the Mac

Run the command your agent sent from the top level of the unzipped folder. For Holly, I used the following.

```sh
python3 personalize.py --name Holly
open native/Deck.xcodeproj
```

This writes `native/Deck.local.xcconfig` and gives both targets matching names and IDs. Keep the file for future updates. Existing IDs are reused. If you have your own registered ID, pass `--bundle-id com.yourdomain.Deck`. The Watch suffix is automatic. The name on the Home Screen is set at build time. The name inside the app comes from the connected agent.

1. In Xcode, select the blue **Deck** project. Under **Targets**, choose your Apple development team in **Signing & Capabilities** for **Deck** and **DeckWatch**. Leave automatic signing on.
2. Connect your iPhone, choose the **Deck** scheme and your phone, and press Run. Follow Apple's pairing and Developer Mode prompts. The project targets iOS 18 and watchOS 11 or later. I built it in Xcode 27.1.
3. With the Watch paired, install the companion from the iPhone’s Watch app if needed, or run **DeckWatch** from Xcode with the paired Watch selected. For a simulator pair, run both schemes on paired destinations.
4. Connect Tailscale on the iPhone. Tap **Connect** in Deck, paste the full private address including the port, and tap **Connect** again. [See the setup screen](screens/settings.jpg). Open Deck on the Watch. If the button still says “Connect on iPhone,” tap **Sync with Watch** in iPhone settings.

The ZIP contains source. You sign your own build. The project doesn’t require an invitation or access to my account.

## Try it

Keep both apps open for the first test. Tap the red circle on the Watch and say “The parcel is behind the red door.” Tap the square to save. After the note arrives, ask “Where’s my parcel?”

Swipe left from Record to see recent replies. Open the answer and tap **Listen**. Swipe right from Record for originals. If the Watch asks for an audio route, choose one. The phone has **Notebook**, search, **Write**, **Reply** and the original audio. The recording limit is one minute.

In iPhone settings tap **Try Santa’s notes**. The host transcribes the four clips and gives them to your agent in a fresh conversation. You’ll see how it handled the suitcase. **Back to answer** takes you to the text and audio. The gift icon in the header always opens the saved example.

<table>
<tr>
<td width="32%"><img src="screens/record.png" alt="Record on Watch"></td>
<td width="32%"><img src="screens/reply.png" alt="Apple Watch with the answer and Listen button"></td>
<td width="36%"><img src="screens/phone.jpg" alt="The same reply on iPhone"></td>
</tr>
</table>

## Set up the host yourself

I used a single-user Linux host with Python 3.12, venv, OpenClaw 2026.12.10 and Tailscale. Use the same unprivileged user that runs OpenClaw. The phone and host have to be on the same tailnet. The Watch connects through the phone.

* Check `openclaw agent --help` for `--agent`, `--session-key`, `--message-file` and `--json`. Pick an existing chat agent with an authenticated model using `openclaw agents list`. Use a dedicated workspace with no delivery bindings. I recommend restricting that agent’s tools to `session_status`. [Agent setup](https://docs.openclaw.ai/cli/agents) · [Tool policy](https://docs.openclaw.ai/gateway/config-tools/tool-policy)
* Enable MagicDNS and HTTPS for [Tailscale Serve](https://tailscale.com/docs/features/tailscale-serve). Make sure this OS user can run Serve. Restrict the selected host port to your own devices. The phone must use an untagged Tailscale login. The default is the owner of the host. For a tagged server or another owner, add `--login` with the iPhone owner’s exact Tailscale login.
* Copy the release to the host or clone it below. Replace `deck` after `--agent` with your agent ID. If you already have the ZIP, start with the test command in its root.

```sh
git clone --depth 1 --branch v1.0.0 https://github.com/KartikC/openclaw-deck.git
cd openclaw-deck
python3 -m unittest
python3 -m bridge.setup --agent deck
~/.local/share/openclaw-deck/venv/bin/python -m bridge.server serve --agent deck
```

Setup creates a private Python environment, installs [the packages](../bridge/requirements.txt), downloads the voice models and tests transcription and audio encoding. The installer prints the exact command to start the bridge. Leave it running. Use the `https://…ts.net:15443` address it prints on your phone. Control-C stops Deck and its temporary Serve route. To start it again, rerun the last command from the same folder.

Pass the same options to setup and serve.

| Option | When to use it |
| --- | --- |
| `--name Holly` | Override the agent identity for display only. |
| `--model large-v3-turbo` | Use a larger local speech recognizer. The default is `small`. |
| `--no-voice` | Keep voice input and skip spoken replies. |
| `--text` | Use typed notes and the included gift transcripts. Watch recording will be disabled. |
| `--port 17990 --https-port 16443` | Pick unused loopback and Serve ports if the defaults are taken. |
| `--state /absolute/path` | Keep a separate notebook for a different agent or owner. Use an empty directory with mode 700. |

To check an install with the bridge stopped, change `serve` to `doctor`. If packages are unavailable, try Python 3.12 on Linux. If the app says **Offline**, check that the process is running, the phone is signed into the expected tailnet and the full HTTPS port is in the URL. Keep TLS enabled.

## What gets saved

* Each device saves its own captures before transfer. An offline capture keeps its original ID. The phone retries on launch and while active. Open both apps to resume a transfer. Test [background file delivery](https://developer.apple.com/documentation/watchconnectivity/wcsession/transferfile(_:metadata:)) on hardware.
* The bridge stores the original, transcript and result in SQLite under `~/.local/share/openclaw-deck/notebook`. A notebook is bound to one login and agent. Use a new state directory if either changes. Recordings and text remain until you remove the local data. Consider your backup and disk encryption settings.
* [Whisper](https://github.com/SYSTRAN/faster-whisper) transcribes audio on the host. Text goes to your configured OpenClaw model. Your provider’s costs and retention policy apply. Normal notes share a conversation and depend on its context window. Each gift example starts a fresh session and uses four model calls.
* [Piper](https://github.com/OHF-Voice/piper1-gpl) prepares [English speech](https://huggingface.co/rhasspy/piper-voices/blob/main/en/en_US/ljspeech/medium/MODEL_CARD) as soon as an answer is ready. It reads up to 1,100 characters or 110 seconds. Tap **Listen** to play it. Say “text only” for a single reply or switch off **Prepare audio replies** in settings.
* The bridge listens on 127.0.0.1 behind Tailscale Serve and checks the forwarded login. Other processes on the host could forge that header. Other devices signed in as you may have access. Use a trusted machine and restrict tailnet access. Never enable Funnel or put the OpenClaw gateway token into the app.
* The bridge never sets `--deliver`. Your agent keeps its own permissions and memory settings. Set those up before connecting. Start with fictional data. A failed model call requires a manual retry because the model may already have received it.

I checked the paired simulators, the open Duo layout and a Linux host. I haven’t tested this release on a physical pair. Background delivery, Watch audio routing and microphone quality still need that test.
