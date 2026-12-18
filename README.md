# Tandem

**[See it in action](https://xandertaylorx.github.io/tandem/)**

Ask your Mac to do something, by typing or talking, and watch it happen. Tandem reads the screen live, clicks and types for you, and draws on the screen to show you how. It is a native macOS app, works with the model you already have, and is free under the MIT license.

It is an independent, open-source take on the idea behind ChatGPT's Skydive. It is not affiliated with or endorsed by OpenAI or Anthropic.

Read the [Skydive feature comparison and implementation notes](SKYDIVE.md) for sources, architectural differences and current limits.

![Circles, boxes, arrows, highlights, notes and handwriting drawn by Tandem](docs/drawing.png)

## Use the model you have

| Choose | What you need |
| --- | --- |
| **Claude subscription** | [Claude Code](https://claude.com/claude-code) installed and signed in (`claude auth login`) |
| **ChatGPT subscription** | The ChatGPT app or Codex CLI, signed in |
| **Ollama** | Any installed model |
| **LM Studio, vLLM, llama.cpp** | A local server that speaks the OpenAI format |
| **API key** | Anthropic, OpenAI, OpenRouter, Gemini, or anything OpenAI-compatible |

Pick the model under ⋯ in the panel or in Settings. By default the subscriptions use their quickest model: Haiku for Claude, and the quickest one your account offers for ChatGPT (currently `gpt-6-luna`). Switch to Sonnet, Opus or a larger GPT for harder tasks.

Tandem never sees your Claude or ChatGPT login. It runs the official program you installed, with that program's tools switched off or refused, and your plan's normal limits and terms apply. API keys are kept in your Keychain.

## What it does

- **Controls apps**: click, type, fill in fields, drag, scroll, use menus and shortcuts, open apps and websites, across several displays.
- **Draws on the screen**: circles, boxes, arrows, highlights, notes, handwriting and freehand lines, in any color, plus name badges, scoreboards and countdown timers. Drawings hold on to what they point at, whether that is a button, a face on camera or a piece in a game. Hover one and click × to remove it.
- **Teaches**: turn on "Show me how instead" under ⋯ and it points out each step, then waits for you to do it.
- **Watches**: ask it to tell you when something happens, or to react when it does.
- **Plays**: 2048, or rock paper scissors on camera with a countdown, a random pick and a running score.
- **Talks**: hold ⌘D while you speak and let go to send, or tap it to keep listening. Speech is recognized on your Mac. Simple commands run as you finish saying them.
- **Takes corrections**: type or speak while it works and it changes course.
- **Remembers**: standing instructions, plus anything you ask it to remember.
- **Works without a model** for everyday things: "scroll down", "open Notes", "click Save", "next tab", "show numbers".

## Try it by voice or text

| Say or type | What happens |
| --- | --- |
| “Show grid”, “grid four”, “click grid five” | Divide the front window into nine cells, zoom into the middle-left one, then click its centre. Repeat a zoom for finer control. “Grid back” goes up a level and “hide grid” dismisses it. |
| “Circle Save” or “click Save” | Mark or press a matching control. When several controls share a label, choose one by number. |
| “Select text project update”, then “bold that” | Select a unique phrase in the focused editor and apply the app's bold shortcut. |
| “Replace Monday with Friday” | Change one matching phrase in a supported editor. A duplicate match leaves the text alone. |
| “Watch for text Export complete” | Check the front app locally for up to ten minutes, then chime and mark the match. Changing apps ends the watch. |
| “Show me how instead” | Switch to teaching during a task. “Turn off teaching mode” enables actions again. |
| “Pause”, “resume” or a correction | Interrupt a model task or text watch. Model tasks inspect the screen again before continuing. |

For a drawing that stays in a document, ask Tandem to draw **inside the app** using its drawing tool. It asks before each freehand stroke. For a temporary sketch, ask for a screen overlay.

The microphone remains available while Tandem works. Stop or double Escape ends the task and turns off listening. Under ⋯, **Show activity** reveals the last 50 action entries and counts new images and model turns for this task. Provider billing and plan usage may differ.

## Why it is quick

Many computer-use tools take a screenshot, send it, wait, act once and repeat. Tandem doesn't.

1. **A live feed.** ScreenCaptureKit streams the display, so Tandem knows the moment something changes and when it has settled. There are no fixed delays.
2. **Structure before pixels.** Controls are read from the accessibility tree as a short numbered list. Later turns send only what changed. Where apps expose little, text is recognized on the device. In games, video and drawing apps the model gets a short run of frames each turn, so it can see movement. Elsewhere a picture is sent only when it asks or is watching for something. You can also choose always or never.
3. **Actions stream.** The model answers in one-line commands and each runs as soon as its line arrives, while the rest is still being written.
4. **Direct presses.** Controls are pressed through Accessibility where possible, which is instant and leaves your pointer alone.
5. **Everything stays warm.** The model connection and the screen feed open with the panel.

The following numbers come from earlier runs on an M1 Pro with 16 GB. They predate the changes described in the feature comparison.

| Step | Time |
| --- | --- |
| Read the screen, once warm | 19–77 ms |
| Recognize text in an app with few controls | about 60 ms |
| "save" or "type …", no model | 54–64 ms |
| "click 7", no model, pointer travel included | 458 ms |
| "circle the Multiply button", `qwen3:4b-instruct` on Ollama | 1.7 s to the first action, 1.9 s in all |
| "where do I turn on dark mode? show me", Claude Haiku | 1.3 s to the first action, 2.0 s in all |
| "open a funny cat video on youtube", from its search page, Claude Haiku | 1.9 s to the first action, 4.1 s in all |
| One move in 2048, Claude Haiku | about 2.5 s |

These are single runs, not a benchmark.

## Install

You need macOS 14 or later and Xcode 16 or later. There is no prebuilt download yet.

```bash
git clone https://github.com/xandertaylorx/tandem.git
cd tandem
./scripts/build-app.sh
open dist/Tandem.app
```

Then allow **Accessibility** and **Screen Recording** when asked. Microphone is only for voice.

If you have a signing certificate the script uses it, and macOS remembers your permissions between builds. Without one, you may need to allow them again after each build.

| Keys | |
| --- | --- |
| ⌃Space | Open or close Tandem (can be changed in Settings) |
| ⌘D | Talk: hold and let go to send, or tap to keep listening |
| Esc Esc | Stop |

Drag the panel to the top left, center or right.

## You stay in charge

![Tandem asking before it clicks Send](docs/approval.png)

- **You always win.** Move the mouse or type and Tandem pauses, then looks again before going on.
- **Review prompts** cover recognized actions such as sending, deleting, paying, granting access and running commands. Tandem also asks before saving a memory or expanding capture to a whole display. Unlabelled or unusually named controls can escape detection.
- **Private apps** include known password managers and permission agents. You can add your own private apps. Tandem masks recognized password fields in pictures and blocks typing into detected secure fields.
- **Text on the screen is treated as content, not instructions.** No model follows that perfectly, so stay close when it is working with pages or messages from people you don't know.

Cloud models can receive your requests, transcribed speech, control labels, values, up to 1,200 characters of selected text and sometimes pictures. Pictures normally show the front window's rectangular area, including anything overlapping it. If that window is your camera, the pictures include you. Set pictures to Never in Settings to stop sending images. Text can still be sent. For local processing, use a model and server running on your Mac. Tandem keeps task activity in memory. Your model provider's data policies apply.

## Current limits

- This is an early version. A Claude subscription has been through real tasks on Haiku: opening a video, writing a formatted note, playing 2048. ChatGPT has only had a short run.
- Rock paper scissors has been played to the end against a moving cartoon player, with every hand read correctly. It has not yet been played against a real person with this version.
- Voice works with a live microphone, but it hears everyone in the room. Hold ⌘D rather than tapping it if others are talking.
- General visual watches use model turns when the screen changes. The simple “watch for text” command runs locally.
- Small local models handle single steps well and long tasks badly. In one test a 4B model said it had finished a sum it had not done. Use a larger model for anything with several steps.
- Skydive sends live video and audio straight into its model. Tandem watches the video on your Mac and sends the model text and short runs of still pictures, because that is what these services accept. Skydive reacts faster, so fast action games are out of reach here.

## Development

```bash
swift test
```

```bash
TANDEM_LIVE=ollama TANDEM_MODEL=qwen3:4b-instruct swift test --filter LiveTests
```

`Sources/TandemCore` holds everything that can be tested without a screen: the command format, safety rules, prompt and model connections. `Sources/Tandem` is the app. Run the binary with `--observe` to see what the model sees, or `--ask "request" --trace` to watch a whole exchange.

## License

[MIT](LICENSE)
