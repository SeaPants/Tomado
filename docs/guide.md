# Tomado Guide

[← README](../README.md) · [日本語](guide.ja.md)

Everything Tomado does, in detail.

- [Features](#features)
- [Keyboard Shortcuts](#keyboard-shortcuts)
- [Task Priority](#task-priority)
- [Timer Presets](#timer-presets)
- [Timetable Mode (⌘⇧K)](#timetable-mode-k)
- [Import/Export Format](#importexport-format)

## Features

- **Pomodoro Timer**: Work sessions, short breaks, and long breaks with customizable durations
- **Timetable Mode**: Wall-clock Pomodoro — phases are decided by your class/period schedule, not by when you press play
- **Task Management**: Simple task list with priority levels (!, !!, !!!); new tasks land at the top of their priority group (switchable to the bottom in Settings)
- **Task Notes**: Attach context to a task via indented bullets (`-` lines under a task)
- **Right-Click Menu**: Rename a task or add a subtask right in the row (Enter to save, Esc to cancel), edit its notes, or duplicate it along with its subtasks
- **Undo**: ⌘Z takes back any change to your tasks or the day plan, and a cycle reset
- **Honest Time**: Each task shows the time you actually worked. Sleep is never counted, and when a break ends while you are away, the next session waits until you touch the keyboard or mouse (can be turned off)
- **Automatic Tracking**: While Tomado is running, it logs which app is in front (name and time only, kept on your Mac). For apps you choose, work is logged by window title instead, which needs the Screen Recording permission. Work done in parallel overlaps, so three things in one hour count as three hours. The log stands on its own; put an entry into a task once and the same work goes there by itself. Off by default (Settings → Tracking)
- **Do Later**: ⌘L moves a task behind the others of the same priority (or behind its sibling subtasks) and picks the next one. The priority order never changes
- **Due Dates**: Start a title with a date ("1/15 Report", "tomorrow Report") and it becomes the due date, highlighted as it gets close. Sort by due date from the "…" menu
- **Review**: ⌘⇧Y shows where your time went, by day or week
- **Quiet During Calls**: While any app uses the microphone, phase changes arrive as notifications only: no sounds and no full-screen break
- **Menu Bar & Global Shortcuts**: Time left in the menu bar; ⌃⌥P and ⌃⌥I work from any app (both can be turned off)
- **Uncomplete**: A task you mark incomplete again goes back where it was, and Tomado asks whether its completed subtasks should come back too
- **Subtasks**: Organize tasks hierarchically with drag & drop — drop onto a row to nest it, drop onto the line between rows (or below the list) to pull it back out
- **Auto-cascade**: Confirmation modal when completing a parent with incomplete subtasks; when the last subtask is done, focus returns to the parent so you decide when it is finished; otherwise auto-advances to the next subtask of the same parent, or to the top of the list. The selected task is remembered across launches
- **View Modes**: Toggle between separated view and hierarchy view
- **Minimal Mode**: Compact floating window showing only the timer — small, draggable, optionally always-on-top
- **Strict Break**: Optional fullscreen break overlay with rotating wellness reminders, hold-to-skip
- **Quick Capture**: Capture stray thoughts from any app without breaking flow (⌘⇧I, or ⌃⌥I anywhere); they go to the end of the list
- **Day Plan**: A strip of today's 15-minute boxes under the timer (light = planned, solid = worked). Open the side panel (⌘⇧D) and drag tasks onto the timeline; drag a block to move it, drag its bottom edge to resize, drag it sideways out of the timeline to remove it. Browse the last 30 days with the arrows, and place what was left from your last plan in one click. Optionally show calendar events as busy so you plan only into free time: pick which Mac calendars to read, and/or add ics URLs and set the hours shown (Settings → Plan). When a planned block starts, Tomado suggests switching to it (⌘J) without changing your task on its own
- **Completion Burst**: A small check-and-sparkle on completion, with confetti for bigger wins (finishing a task with subtasks, or the last subtask)
- **Keyboard-First**: Comprehensive keyboard shortcuts for all actions
- **Import/Export**: Markdown-based clipboard import/export with hierarchy and notes
- **Localization**: English and Japanese support

## Keyboard Shortcuts

| Shortcut | Action |
|----------|--------|
| ⌘P | Play/Pause timer |
| ⌘D | Complete current task |
| ⌘L | Postpone current task |
| ⌘S | Skip current phase |
| ⌘R | Reset cycle |
| ⌘⇧M | Toggle minimal window mode |
| ⌘⇧T | Toggle timer preset (🐇/🐢) |
| ⌘⇧K | Toggle timetable mode |
| ⌘⇧V | Toggle view mode |
| ⌘⇧S | Sort by priority |
| ⌘⇧P | Toggle topmost |
| ⌘⇧I | Quick Capture (capture without breaking focus) |
| ⌘⇧D | Toggle day plan panel |
| ⌘J | Switch to the planned task |
| ⌘Z / ⌘⇧Z | Undo / Redo |
| ↑ / ↓ | Select a task (while the input field is empty) |
| ⌘, | Settings |
| ⌘/ | List of all shortcuts |
| ⌃⌥P | Play/Pause from any app |
| ⌃⌥I | Quick Capture from any app |
| ⌘⌫ | Delete completed tasks |
| ⌘⇧⌫ | Delete all tasks |
| ⌘⌥V | Import from clipboard |
| ⌘⌥C | Export to clipboard |
| Enter | Add task (!!) |
| ⇧Enter | Add task (!) |
| ⌘Enter | Add task (!!!) |

## Task Priority

- `!` Low priority (gray)
- `!!` Medium priority (blue) - default
- `!!!` High priority (red)

## Timer Presets

| | Focus | Break | Good for |
|---|---|---|---|
| 🐇 Short Focus | 12 min | 3 min | Getting started, small tasks |
| 🐢 Deep Focus | 35 min | 10 min | Writing, hard problems |

You can change every length in Settings.

### Where the numbers come from

We found no study showing that one length is best. Here is what research does say, including the parts that do not favor a timer.

**Short breaks help you feel better.** A meta-analysis of breaks of up to 10 minutes found small gains in energy and small drops in fatigue. It found no clear overall gain in performance (Albulescu et al., 2022).

**Studies disagree on whether a timer beats choosing your own breaks.** Three experiments with university students compared the two:

| Study | Fixed breaks | How students felt | Work done or test score |
|---|---|---|---|
| Biwer et al. (2023), 87 students | 12 + 3 or 24 + 6 min | Better with fixed breaks: less tired and distracted, more focused and motivated | No clear difference |
| Smits et al. (2025), 94 students | 25 + 5 min | Similar overall, but fatigue rose and motivation fell faster with fixed breaks | No clear difference |
| Göksu et al. (2026), 176 students | 12 + 3 min | Better with self-chosen breaks: more energy, focus and motivation, less distraction | No clear difference |

**Where 🐇 and 🐢 come from**

- **12 + 3 minutes** is a schedule tested in two of these experiments. In the 2026 one, many students found the breaks too frequent and too short.
- **35 + 10 minutes** is a schedule Ogut (2025) suggests for studying anatomy, in a review of the Pomodoro Technique. The review did not test it.

So treat both as starting points. If 🐇 keeps interrupting you, switch to 🐢 or set a longer time.

**References**

- Albulescu, P., Macsinga, I., Rusu, A., Sulea, C., Bodnaru, A., & Tulbure, B. T. (2022). "Give me a break!" A systematic review and meta-analysis on the efficacy of micro-breaks for increasing well-being and performance. *PLOS ONE*, 17(8), e0272460. https://doi.org/10.1371/journal.pone.0272460
- Biwer, F., Wiradhany, W., oude Egbrink, M. G. A., & de Bruin, A. B. H. (2023). Understanding effort regulation: Comparing 'Pomodoro' breaks and self-regulated breaks. *British Journal of Educational Psychology*, 93(S2), 353–367. https://doi.org/10.1111/bjep.12593
- Göksu, A., Wiradhany, W., & de Bruin, A. B. H. (2026). When to take a break: Comparing effects of systematic short (Pomodoro) and self-regulated breaks on subjective experience and actual learning. *Behavioral Sciences*, 16(7), 1158. https://doi.org/10.3390/bs16071158
- Ogut, E. (2025). Assessing the efficacy of the Pomodoro technique in enhancing anatomy lesson retention during study sessions: A scoping review. *BMC Medical Education*, 25(1), 1440. https://doi.org/10.1186/s12909-025-08001-0
- Smits, E. J. C., Wenzel, N., & de Bruin, A. (2025). Investigating the effectiveness of self-regulated, Pomodoro, and Flowtime break-taking techniques among students. *Behavioral Sciences*, 15(7), 861. https://doi.org/10.3390/bs15070861

## Timetable Mode (⌘⇧K)

An ordinary Pomodoro starts when you press play. **Timetable mode inverts that**: you give Tomado your period schedule, and the wall clock decides the phase. Open the app at 14:12 and it already knows you are in the second session of period 3.

Edit the schedule in Settings — one period per line, 24-hour time (several periods on one line are read too, so pasting works):

```
1  09:00-10:40
2  10:50-12:30
3  13:30-15:10
4  15:20-17:00
```

Each period is divided into **equal sessions** (focus + break), so a period is exactly N cycles, breaks included. 🐢 uses the configured session count and 🐇 twice as many, which makes **🐇 × 2 = 🐢** exact in focus, break and cycle length. With the default 3 sessions and a 4:1 focus/break ratio, a 100-minute period gives:

| | Focus | Break | Cycle | Per period |
|---|---|---|---|---|
| 🐢 | 26:40 | 6:40 | 33:20 | × 3 = 100 min |
| 🐇 | 13:20 | 3:20 | 16:40 | × 6 = 100 min |

Every 🐢 session starts where a 🐇 session starts, so switching granularity never drifts off the timetable — mid-session it can move you between focus and break.

A period's last break runs straight into the recess: the 6:40 break at 10:33 continues until period 2 starts at 10:50, and lunch works the same way.

Notes:

- **Play/pause means "am I working on this task"** — it gates task time tracking. The countdown follows the clock either way, and the chime rings at every boundary.
- **Skip is disabled** while the timetable runs: you cannot skip a wall clock.
- **Outside the timetable** (before the first period, after the last) Tomado falls back to the normal 🐇/🐢 presets, so evenings work as before.
- **Strict Break** leaves recesses longer than 20 minutes alone, so lunch stays yours.
- The schedule applies **every day**. Use ⌘⇧K to switch it off on days you are not on it.

## Import/Export Format

Tasks use Markdown checkbox format. Priority is indicated by trailing `!` marks.

**Import formats:**
```markdown
- [ ] Task with medium priority
- [ ] High priority task !!!
- [x] Completed task
  - [ ] Subtask (indented)
- [ ] Task with notes
  - This is contextual note attached to the task
  - Another line of note
```

Indented bullets without checkboxes (and quote lines with `>`) are imported as **notes** attached to the parent task.

With "Allow list format" enabled in settings:
```markdown
- Task without checkbox
1. Numbered list item
* Asterisk list item
```

Note: enabling "Allow list format" makes indented `-` bullets become subtasks rather than notes. Disable it to use notes.

**Export format:**

```markdown
- [ ] Task !!
  - [ ] Subtask !!
- [x] Completed task !!!
- [ ] Task with notes !!
  - Contextual note
```

Note: Priority marks are written for every task (including subtasks) so an export → import round trip is lossless. Notes are exported as indented bullets under their task.

Indent style (spaces/tab) is configurable in settings.
