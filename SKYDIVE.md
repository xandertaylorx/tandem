# Skydive research and Tandem implementation notes

Reviewed on 18 December 2026, updated for version 0.2 on 21 December. This comparison covers the publicly described desktop experience. The Tandem column describes the source code. Timings and how they were taken are in the [README](README.md#why-it-is-quick).

## What a session can do

| Capability | Skydive | Tandem on macOS |
| --- | --- | --- |
| Start and steer | Open from the desktop app or a shortcut, speak or type, and correct a task in progress. Speech can trigger work mid-sentence. [Product overview](https://openai.com/index/meet-skydive/) | Floating panel, configurable shortcut, tap or hold ⌘D, or hold the right ⌘ key in any app, on-device transcription, corrections while working, and explicit Pause and Resume. A spoken correction can pause a task as soon as the recognizer picks up its first words. |
| Understand the screen | A continuous desktop video feed lets the model track changes during actions. [How Skydive works](https://openai.com/index/meet-skydive/) | ScreenCaptureKit supplies local frames. Accessibility provides controls and selected text. Vision reads text in the visible region. Image-capable models can receive ordered groups of JPEGs. A local text watch can wait for a status without repeated model turns. |
| Operate apps | Navigate between apps, click, type, scroll and edit a document as the user gives feedback. [ChatGPT Learn](https://learn.chatgpt.com/docs/features/skydive) | Direct Accessibility presses, keyboard shortcuts, menus, fill, scroll, press and hold, drag, app launch and web navigation. Use a numbered control or a nested grid for precise targeting. |
| Edit and create | The launch demonstrations included formatting email, drawing a diagram, using Illustrator, finding a moment in a video and playing games. [CNET demonstration chapters](https://www.youtube.com/watch?v=gFV1engMDMM) | Select a unique phrase for formatting, replace just that phrase, or draw a path with an app's active tool. Video and camera tasks depend on sampled frames and model speed. |
| Teach and annotate | Explain with text, point out the next control and draw over the screen. Users can change text and background colours and dismiss individual marks. [Overview](https://openai.com/index/meet-skydive/) and [controls](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac) | Switch teaching on during a task. The app blocks control actions in this mode. Labels, shapes, freehand lines, timers, tags and pinned cards remain separate from document edits. |
| Take over | Mouse and keyboard input take priority. A task can resume after the user pauses. Stop and double Escape interrupt it. [User guide](https://learn.chatgpt.com/docs/features/skydive) | User input invalidates actions based on an older observation. Corrections cancel the current request and wait for input cleanup. Resume requests a fresh view. Stopping also switches off the microphone. |
| Personalize | Custom instructions, memory controls, shortcuts, panel position, action speed and model speed. [Settings](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac) | Saved instructions, review before adding a memory, model picker, provider-specific priority setting, three action speeds, private apps and image preferences. |
| Manage usage | Skydive shares plan allowances with ChatGPT Work and Codex. Listening time counts and usage thresholds can pause a session. [Usage guide](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac) | Show activity lists recent actions, model turns and new image attachments for the task. These counts exclude warm-up, retries and replayed history. They cannot predict provider charges or plan balances. |

## Where the implementations differ

OpenAI describes a dedicated inference stack receiving live audio and video, plus synchronous safety monitors. Its published speed comparisons use particular models and computer-use benchmarks. They do not establish a performance target for a local model or subscription CLI. [Launch article](https://openai.com/index/meet-skydive/) and [Skydive safety appendix](https://deploymentsafety.openai.com/gpt-6-1-terra/skydive)

Tandem keeps microphone audio on the Mac and uses transcripts. A cloud provider can receive requests, window and control text, selected text and, when enabled, pictures. A picture normally shows the front window's rectangular area. Other content overlapping that rectangle can be visible. A request to view a whole display requires review. Provider retention policies still apply.

Tandem uses local rules, visible labels, app identities, focus checks and explicit approvals. Unlabelled controls, changing interfaces, speech recognition errors and misleading screen text can still cause mistakes. A mouse or keyboard event already delivered to another app cannot be recalled. Keep the task in view.

## Practical limits

- Phrase selection requires an editor exposing its text, selected range and selected text through Accessibility. A missing or repeated match stops the local edit.
- Grid locations are relative to the visible front window. Reset the grid after scrolling or changing the document.
- A simple text alert checks the front app for up to ten minutes. It can match text already present and can miss short-lived changes. Switching apps ends the watch. Resuming starts a new watch.
- A stroke uses the selected tool in the document. Choose the tool first and review the destination. For a temporary annotation use an overlay line.
- Tandem remains a native Mac application. There is no Windows client or direct access to Skydive's audiovisual model in this project.

## How it draws

Seen in the [launch livestream](https://openai.com/index/meet-skydive/), December 2026. Skydive never covers the screen with a sheet. Drawings are small and sit in empty space beside the work: a scissors sketch with a one-word caption, a score above each player's head, and a reference clock about a sixth of the window wide with a three-line list under it. Lines are thin, words are few and have no box unless they need one, and text is dark on light areas and light on dark ones.

Tandem follows the same rules in its own style. Words have no plate over empty screen and a plain dark or light one elsewhere. Diagrams are cards sized to their contents, placed by the app in the clearest spot nearby. Cards, diagrams and sketches always show a close button.
