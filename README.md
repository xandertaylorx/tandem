# Tandem

**[See it in action](https://tandem.crooli.com/)**

Ask your Mac to do something, by typing or talking, and watch it happen. Tandem reads the screen live, clicks and types for you, and draws on the screen to show you how. It is a native macOS app, works with the model you already have, and is free under the MIT license.

It is an independent, open-source take on the idea behind ChatGPT's Skydive. It is not affiliated with or endorsed by OpenAI or Anthropic.

Read the [Skydive feature comparison and implementation notes](SKYDIVE.md) for sources, architectural differences and current limits.

[![Watch the 33 second trailer: Tandem, a second cursor for your Mac](docs/media/tandem-trailer.jpg)](https://tandem.crooli.com/#film)

![Six drawings by Tandem: a line chart, a ring chart, a mind map, a cycle, a timeline and a sketch of a mug](docs/drawings.jpg)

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
- **Talks**: hold the right ⌘ key in any app (or any key you choose in Settings › Behavior) while you speak and let go to send, even while Tandem is working. With the panel in front, ⌘D does the same, and a tap keeps it listening. While you talk the panel shrinks to a small bubble; click it to stop. Holding the key silences the Mac until you let go, so a video is not heard as you. When it keeps listening, the Mac's own sound is cancelled out of the microphone instead. When you are not using it, the panel tucks away to a small handle at the top of the screen. Speech is recognized on your Mac. On macOS 26 and later two recognizers listen together, one of them told the names on your screen, and the model sorts out what was meant. Simple commands run as you finish saying them.
- **Takes corrections**: type or speak while it works and it changes course. Start with "and then" to add a step without interrupting.
- **Replies in place**: answers form like a drop of liquid and type out in a small bubble near what they are about, in empty space where there is some, black or white to stand out from what is behind it. Hover to keep one, or click × to dismiss it. Long answers and problems appear in the panel.
- **Sketches**: ask for a picture and Tandem draws it in a clear spot, or on a sheet of paper when the screen is busy or dark.
- **Explains**: ask how something works and it draws a small diagram on a card beside your work, laid out by the app, with an X to close it.
- **Charts**: ask for figures and it plots them to scale: lines (one or several), bars, side-by-side bars, pie, scatter, funnel and progress. Say "now do it as bars" to change one that is up. Figures you do not give come from the model's memory.
- **Diagrams**: timelines, mind maps, Venn diagrams, comparisons, tables, steps, cycles and trees, each on a card beside your work.
- **Games**: play noughts and crosses on a grid that keeps every move in its square.
- **Chats**: choose **Open chat window** under ⋯, or say "open chat", for a window with your saved chats and any model you have set up.
- **Works on code**: in the same chat, name a folder and Tandem reads, searches and edits the files and runs commands there. See [Chat and code](#chat-and-code).
- **Remembers**: standing instructions, plus anything you ask it to remember.
- **Works without a model** for everyday things: "scroll down", "open Notes and close Safari", "click Save", "next tab", "turn it up", "search YouTube for lo-fi".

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

For a drawing that stays in a document, ask Tandem to draw **inside the app** using its drawing tool. It asks once before drawing in a page. For a temporary sketch, ask for a screen overlay.

The microphone remains available while Tandem works. Stop or double Escape ends the task and turns off listening. Under ⋯, **Show activity** reveals the last 50 action entries and counts new images and model turns for this task. Provider billing and plan usage may differ.

## Chat and code

Ask for a chart, a diagram or a picture and it appears in the reply. The chat and the on-screen drawings share the same drawing code, so every kind works in both, and you can copy one as a picture.

![A budget as a pie chart and then as bars, inside a chat](docs/media/chat-chart.jpg)

**You don't have to wait.** Send the next message while an answer is still being written. It waits above the message box, where you can edit it, remove it or send it now. After a stop or a problem, waiting messages are held until you send them.

![Two messages waiting while an answer is written](docs/media/chat-queue.jpg)

- **Pictures and files:** drop, paste or choose them (⌘U). Pictures are made smaller, and PDFs, Word files, code and other text are sent as words, up to 60,000 characters each. They go to your model, which must be able to see pictures.
- **Voice:** click the microphone, or hold your talk key while the chat is in front. The words go in the message box and are not sent until you send them.
- **Editing:** ↑ in an empty box, or the pencil beside a message, takes it back. Sending replaces it and everything after it. Files that were changed stay as they are.
- **Other apps:** ask the chat for something elsewhere on your Mac and, once you agree, the bar does it. The bar hides while the chat is in front and comes back when you leave. ⌃Space shows it at any time.
- **Keeping order:** pin, search (⌘F), rename and export chats as Markdown. Esc stops an answer, and ⇧⌘[ and ⇧⌘] move between chats.

**It can look things up.** The chat searches the web, opens pages when it needs more, and links to its sources.

- With a Claude or ChatGPT subscription, or an Anthropic or OpenAI key, the search words go through that service. API searches can cost extra, and searching with an API key has not been tried live yet. Other models look in Wikipedia.
- Pages are fetched straight from their sites by your Mac. Tandem asks before opening an address that did not come from you or a search, and never opens addresses on your own network.
- Links to pages that never came back are removed from the answer. The facts can still be wrong, so check anything that matters.
- Click **Web on** under the message box to switch it off.

![An answer with links in the text and its sources underneath](docs/media/chat-web.jpg)

![Tandem's chat window asking before it changes a file, with a terminal beside it](docs/media/chat-terminal.jpg)

Say "go to my paper shop project and fix the tests", or choose a folder under the message box. It is built to work with any model Tandem supports, because the model asks for each step in plain text and the app carries it out. So far it has mostly been tested with Claude Haiku 5.5.

- **Opening a folder** always asks. After that, its files are read without asking and sent to your model, except ones that look like they hold passwords or keys.
- **Edits** show the exact lines and wait for you. You can let a chat edit without asking. **Undo** under a reply puts its files back, until you quit Tandem.
- **Commands** wait for you too, apart from simple looks such as `ls` and `git status`. A command you approve runs with your account's full access, so it can reach outside the folder, and Undo does not cover it.
- **Code** is coloured in replies and in changes, for more than 25 languages.
- **⌘J** opens a terminal in the folder, with your own shell. The **Changes** tab beside it shows what differs from your last commit.
- `AGENTS.md` or `CLAUDE.md` in the folder is read when it is opened.

Chats are kept in `~/Library/Application Support/Tandem/Chats`, readable only by your account. Attached files are copied there too, and are deleted with their chat.

## Why it is quick

Many computer-use tools take a screenshot, send it, wait, act once and repeat. Tandem doesn't.

1. **A live feed.** ScreenCaptureKit streams the display, so Tandem knows the moment something changes and when it has settled. There are no fixed delays.
2. **Structure before pixels.** Controls are read from the accessibility tree as a short numbered list. Later turns send only what changed. Where apps expose little, text is recognized on the device. In games, video and drawing apps the model gets a short run of frames each turn, so it can see movement. Elsewhere a picture is sent only when it asks or is watching for something. You can also choose always or never.
3. **Actions stream.** The model answers in one-line commands and each runs as soon as its line arrives, while the rest is still being written.
4. **Direct presses.** Controls are pressed through Accessibility where possible, which is instant and leaves your pointer alone.
5. **Everything stays warm.** The model connection and the screen feed open with the panel. With a Claude subscription, each new conversation starts with one tiny request, which counts towards your plan, so your first real one is not slow.
6. **One reply where one will do.** When the outcome is predictable, the model finishes in the same reply instead of taking another turn to check.

Measured on 21 December 2026 on an M1 Pro, with Claude Haiku 5.5 through a Claude subscription. "Before" is version 0.1.

In the app, start to finish:

| Request | Before | Now |
| --- | --- | --- |
| "close calculator" | 12.4 s | 0.12–0.15 s, no model |
| "I do not need Calculator any more, shut it" | not measured | 1.5 s |
| Read a web page with 132 controls | not measured | 0.19–0.23 s |

At the model connection, from sending the request to the end of the reply. Medians of three runs with the same 90-control screen. App response time is not included:

| Request | Before | Now |
| --- | --- | --- |
| "click Bluetooth", as the first request | 2.3 s | 1.1 s |
| "close this window" | 1.2 s, then a second turn to finish | 0.9 s |
| "turn on dark mode then export it" | 1.0 s, then a second turn to finish | 0.9 s |
| "draw how the water cycle works" | 2.7 s | 1.2 s |
| "where is export? show me" | 0.9 s | 1.2 s, now with a spoken answer |

These are small samples, not a benchmark.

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
| Right ⌘ | Hold to talk from any app, and let go to send |
| ⌘N, ⌘J | New chat, terminal (in the chat window) |
| ⌘D | The same with the panel in front, or tap to keep listening |
| Esc Esc | Stop |

Drag the panel to the top left, center or right.

## You stay in charge

![Tandem asking before it clicks Send](docs/approval.png)

- **You always win.** Click, scroll or type and Tandem pauses, then looks again before going on. Moving the mouse only holds up drags and drawing. Opening or closing an app, opening a link and media keys carry on, because they do not depend on what you are doing.
- **Review prompts** cover recognized actions such as sending, deleting, paying, granting access and running commands. Tandem also asks before saving a memory or expanding capture to a whole display. Unlabelled or unusually named controls can escape detection.
- **Private apps** include known password managers and permission agents. You can add your own private apps. Tandem masks recognized password fields in pictures and blocks typing into detected secure fields.
- **Text on the screen is treated as content, not instructions.** No model follows that perfectly, so stay close when it is working with pages or messages from people you don't know.

Cloud models can receive your requests, transcribed speech, control labels, values, up to 1,200 characters of selected text and sometimes pictures. Pictures normally show the front window's rectangular area, including anything overlapping it. If that window is your camera, the pictures include you. Set pictures to Never in Settings to stop sending images. Text can still be sent. For local processing, use a model and server running on your Mac. Your model provider's data policies apply.

**Saved conversations.** Tandem writes down what you say, what the model answers, what Tandem does (including text it types) and how long it takes, so you can look back at anything that went wrong. This is on by default. The files are plain Markdown on your Mac, one per day plus one with everything, in `~/Library/Application Support/Tandem/Feedback`. Pictures and full screen contents are not saved, though names of buttons and anything the model quotes can be. Tandem does not upload the files. Say “feedback:” followed by a note, or “that was wrong”, to mark a moment. Read, copy, delete or switch it off in Settings › Feedback.

## Current limits

- This is an early version. A Claude subscription has been through real tasks on Haiku: opening a video, writing a formatted note, playing 2048. ChatGPT has only had a short run.
- Rock paper scissors has been played to the end against a moving cartoon player, with every hand read correctly. It has not yet been played against a real person with this version.
- The recognizers in 0.2.3 were chosen with synthetic British and Irish voices, with and without background noise. In a quiet room the new one got 21 of 126 words wrong, against 44 for the one used before. They have not yet been measured with live speech.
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
