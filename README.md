<div align="center">

# Tomado

**Decide what to do. Press play. See where your day went.**

A Pomodoro timer, a task list, and a day plan in one small Mac window.

[Install](#install) · [What it looks like](#at-a-glance) · [Guide](docs/guide.md) · [日本語](README.ja.md)

[![Latest release](https://img.shields.io/github/v/release/SeaPants/Tomado?color=e0533d)](https://github.com/SeaPants/Tomado/releases/latest)
[![Test](https://github.com/SeaPants/Tomado/actions/workflows/test.yml/badge.svg)](https://github.com/SeaPants/Tomado/actions/workflows/test.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-8a7f7a)](LICENSE)

```sh
brew install --cask SeaPants/tap/tomado
```

<sub>[No Homebrew? First launch blocked?](#install)</sub>

<img src="docs/demo-en.gif" width="720" alt="Typing “tomorrow Send the invoice” adds a task with a due date. It goes on today's plan, the timer runs, and finishing the task sets off confetti.">

</div>

## Install

```sh
brew install --cask SeaPants/tap/tomado
```

No [Homebrew](https://brew.sh)? Download `Tomado.zip` from the [latest release](https://github.com/SeaPants/Tomado/releases/latest) and move Tomado to your Applications folder.

> [!IMPORTANT]
> **macOS blocks the first launch**, because Tomado is not notarized by Apple yet. Open it once, then go to System Settings → Privacy & Security and choose **Open Anyway**.

Free and open source. Needs macOS 14 or later. No account.

## A day with Tomado

**Morning: decide.** Type what is on your mind. `tomorrow Send the invoice` becomes a task due tomorrow. Drag the ones that matter onto today's plan, around your meetings.

**Daytime: do one thing.** Press play, and shrink Tomado to a small floating timer while you work. When something else comes to mind, press ⌃⌥I, write it down, and carry on. It will be waiting in your list.

<img src="docs/scene-focus-en.png" width="720" alt="A document with the small floating timer beside it, and the capture window with “Return the library books” typed in">

**Then: really stop.** Breaks can fill the screen, so you stand up. If you are still away when a break ends, the next session waits for you.

**Evening: look back.** Forgot to press play? Turn on tracking, and Tomado notes which app you were in and for how long. See your day or week, and put that time into the right task.

<img src="docs/scene-review-en.png" width="720" alt="The weekly review with hours per day and per task, and the full-screen break">

## At a glance

<img src="docs/overview-en.png" alt="The Tomado window with labels: task entry, timer, today's strip, work log, task list, day plan and calendar events. Below: minimal mode, quick capture, full-screen break and weekly review.">

## Also inside

- **Two rhythms.** 🐇 12 minutes to get going, 🐢 35 minutes to go deep, or any length you like.
- **Class timetable mode.** Give Tomado your periods, and the clock decides when to focus and when to rest. [How it works](docs/guide.md#timetable-mode-k)
- **Quiet in calls.** While an app uses the microphone, Tomado makes no sound and never covers the screen.
- **Markdown in and out.** Paste a checklist to import it, and copy your list back out.
- **Undo.** ⌘Z brings back a deleted task or a plan you moved.
- **Works with scripts and AI.** Add tasks, plan your day, or see your hours from the `tomado` command or any AI app that supports MCP. Off until you turn it on. [How it works](docs/guide.md#command-line-and-ai)
- **English and Japanese.**

The [guide](docs/guide.md) covers every feature and shortcut. In the app, press ⌘/ for the shortcut list.

## Your data stays on your Mac

There is no account, no cloud, and no analytics. Tomado goes online only to:

- ask GitHub once a day whether a new version is out (you can turn this off)
- load calendar URLs that you add yourself

Tracking is off until you turn it on. It records app names and times. It records window titles only for apps you choose.

Access for other tools and AI is also off until you turn it on. If you connect an AI app, what it reads may be sent to its provider.

## Help and updates

- **Update:** `brew upgrade --cask tomado`. Tomado tells you when there is a new version.
- **Something wrong, or an idea?** [Open an issue](https://github.com/SeaPants/Tomado/issues).
- **Build it yourself:** open `Tomado.xcodeproj` in Xcode and press ⌘R. Run the logic tests with `sh Tests/run.sh`.

---

<sub>**Tomado** = **Toma**to + To**do** + **ma**rk**do**wn · [MIT License](LICENSE)</sub>
