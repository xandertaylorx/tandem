# Tandem

**[See it in action](https://xandertaylorx.github.io/tandem/)**

Ask your Mac to do something, by typing or talking, and watch it happen. Tandem reads the screen live, clicks and types for you, and draws on the screen to show you how. It is a native macOS app, works with the model you already have, and is free under the MIT license.

It is an independent, open-source take on the idea behind ChatGPT's Skydive. It is not affiliated with or endorsed by OpenAI or Anthropic.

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

## Why it is quick

Many computer-use tools take a screenshot, send it, wait, act once and repeat. Tandem doesn't.

1. **A live feed.** ScreenCaptureKit streams the display, so Tandem knows the moment something changes and when it has settled. There are no fixed delays.
2. **Structure before pixels.** Controls are read from the accessibility tree as a short numbered list. Later turns send only what changed. Where apps expose little, text is recognized on the device. In games, video and drawing apps the model gets a short run of frames each turn, so it can see movement. Elsewhere a picture is sent only when it asks or is watching for something. You can also choose always or never.
3. **Actions stream.** The model answers in one-line commands and each runs as soon as its line arrives, while the rest is still being written.
4. **Direct presses.** Controls are pressed through Accessibility where possible, which is instant and leaves your pointer alone.
5. **Everything stays warm.** The model connection and the screen feed open with the panel.

Measured on an M1 Pro with 16 GB:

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
- **It asks first** before sending, deleting, paying, granting access, or running a command in a terminal. The app checks this itself against the real control, so a model cannot skip it. It goes by the names of controls, so an unlabeled or unusually named button can get past it.
- **Password managers and system permission dialogs are off limits**: never captured, read or controlled. You can add your own private apps.
- **Password fields** are never read or typed into.
- **Text on the screen is treated as content, not instructions.** No model follows that perfectly, so stay close when it is working with pages or messages from people you don't know.

What leaves your Mac: with a cloud model, the list of controls and text in the front app, and sometimes pictures. Pictures show only the front window, with everything else greyed out, unless you send it to another display. If that window is your camera, the pictures include you. Set pictures to Never in Settings to stop them. With a local model, nothing. Tandem has no analytics and keeps no logs.

## Current limits

- This is an early version. A Claude subscription has been through real tasks on Haiku: opening a video, writing a formatted note, playing 2048. ChatGPT has only had a short run.
- Rock paper scissors has been played to the end against a moving cartoon player, with every hand read correctly. It has not yet been played against a real person with this version.
- Voice works with a live microphone, but it hears everyone in the room. Hold ⌘D rather than tapping it if others are talking.
- Watching for something uses your plan for as long as it runs, about one short message for each change it checks.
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
