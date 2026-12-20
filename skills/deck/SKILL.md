---
name: deck
description: Set up, verify or troubleshoot Deck for the owner's iPhone and paired Apple Watch with their own OpenClaw, a private Tailscale Serve endpoint, and optional local transcription and spoken replies. Use when the owner asks to install Deck, name their app or connect their Watch.
---

# Set up Deck

Use a private conversation with the owner. Run on the host where the OpenClaw CLI and Tailscale are already configured. Use the same unprivileged OS user as OpenClaw. Deck is for a trusted, single-user machine. Any local process on it could forge the proxy headers. Do not put this on shared hosting.

## Check the host

1. Work from the root of the [Deck release](https://github.com/KartikC/openclaw-deck/releases/tag/v1.0.0). If the owner has only the skill, clone the release into a new directory with `git clone --depth 1 --branch v1.0.0 https://github.com/KartikC/openclaw-deck.git`. Review `bridge/setup.py`, `bridge/requirements.txt`, `bridge/server.py` and `native/README.md`. Keep data, names and local settings outside version control.
2. Check Python 3.11+ with venv, the Tailscale CLI and `openclaw agent --help`. Require `--agent`, `--session-key`, `--message-file` and `--json`. Test the checkout with `python3 -m unittest`. Explain any missing prerequisite. Use the installed version's help if a flag differs. Do not upgrade OpenClaw as a side effect.
3. Use a dedicated agent that can answer from the conversation. Check its effective tools, bindings, instructions, memory and model. Keep it away from private files, browser, shell, messaging, delivery channels and gateway maintenance. An instruction to avoid tools is not access control. If needed, propose creating a separate agent with a fresh workspace, their configured model and only `session_status` allowed. Get the owner's approval before changing agents or config. Use [OpenClaw's agent commands](https://docs.openclaw.ai/cli/agents) and [tool policy](https://docs.openclaw.ai/gateway/config-tools/tool-policy) for that installation. Scope changes to the new agent and verify them. Leave existing agents and global defaults alone.
4. Confirm the iPhone and host are on the same tailnet with MagicDNS and HTTPS enabled. The iPhone must be an untagged user device. Confirm that the intended Tailscale login can reach the selected host port. Limit access to the owner's devices. Read `tailscale serve status --json` locally and choose a free HTTPS port. Leave existing routes intact. Never run a Serve reset, enable Funnel, disable TLS or expose the OpenClaw gateway. Use the product's own sign-in flow if necessary. Never collect tokens in chat.

## Install and connect

The normal install downloads Python wheels, a Whisper model and an English Piper voice. It creates a private directory under `~/.local/share/openclaw-deck`. Audio is decoded on the host. Text goes to the configured model and may incur charges. Explain this and proceed within the owner's authorization.

Run the commands below from the release root. Replace `deck` with the approved agent ID. The display name defaults to the selected agent's identity. If using a separate helper agent, pass `--name "Holly"` with the owner's usual agent name in place of Holly. For a tagged host or a different iPhone owner, add `--login` with the verified Tailscale login. For a port conflict use `--https-port` or `--port`. Pass the same options when starting the server.

```sh
python3 -m bridge.setup --agent deck
~/.local/share/openclaw-deck/venv/bin/python -m bridge.server serve --agent deck
```

The installer prints the exact start command. Prefer that command. Its checks transcribe an included clip and encode a reply silently. If a wheel is missing, try Python 3.12 on Linux. Explain the tradeoff before offering `--no-voice` for transcription only or `--text` for typed notes only. The Watch recorder needs transcription.

Keep the command running in a foreground terminal or in an owner-approved process manager. A shell tool may stop its children when it returns. Do not claim a running service until you have checked the process and its specific private route. If you cannot keep it running, give the owner the exact command to leave open.

## Hand off to the owner

Send the owner the [source download](https://github.com/KartikC/openclaw-deck/releases/download/v1.0.0/Deck-1.0.0.zip), their private HTTPS address with port, and the Mac command printed by setup. Check the name before sharing. For an agent named Holly, the Mac commands look like this.

```sh
python3 personalize.py --name Holly
open native/Deck.xcodeproj
```

Have them choose their signing team for both targets and run Deck on their iPhone. In Deck, tap **Connect** and paste the private address. Then open Deck on the paired Watch. Keep both apps active for the first test. The Watch uses the phone for network access.

Verify a note and a follow-up with fictional data. Ask the owner to use **Try Santa’s notes** if they want to spend four model turns. Confirm that the phone shows the answer and the Watch shows **Listen** after a Watch question. Do not play audio without a request. Report which steps you verified. Keep device steps distinct from host checks.

To stop, interrupt only the Deck process. Confirm its temporary Serve route is gone. Keep the owner's notebook and OpenClaw sessions unless the owner explicitly asks to delete them.

Made by [Kartik Sathappan](https://x.com/sathaxe).
