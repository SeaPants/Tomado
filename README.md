# Tomado

[![Test](https://github.com/SeaPants/Tomado/actions/workflows/test.yml/badge.svg)](https://github.com/SeaPants/Tomado/actions/workflows/test.yml)

<img src="docs/feature.png" alt="Tomado - A minimalist Pomodoro timer that gets out of your way">

A minimalist Pomodoro timer with task management for macOS.

> **Tomado** = **Toma**to + To**do** + **ma**rk**do**wn

## Design Philosophy

**Focus on what matters.** Tomado is built around the idea that productivity tools should get out of your way. No account required, no cloud sync, no distractions—just you and your tasks.

- **Single-window simplicity**: Everything you need is visible at a glance
- **Keyboard-first**: Every action has a shortcut for flow state
- **Research-based**: Timer presets grounded in cognitive science
- **Hierarchical tasks**: Break down work naturally with subtasks
- **Priority-driven**: Three levels (!, !!, !!!) keep decisions simple
- **Local-first**: Your data stays on your machine

## Features

- **Pomodoro Timer**: Work sessions, short breaks, and long breaks with customizable durations
- **Timetable Mode**: Wall-clock Pomodoro — phases are decided by your class/period schedule, not by when you press play
- **Task Management**: Simple task list with priority levels (!, !!, !!!); new tasks land at the top of their priority group (switchable to the bottom in Settings)
- **Task Notes**: Attach context to a task via indented bullets (`-` lines under a task)
- **Right-Click Menu**: Rename a task or add a subtask right in the row (Enter to save, Esc to cancel), edit its notes, or duplicate it along with its subtasks
- **Undo**: ⌘Z takes back any change to your tasks, and a cycle reset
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

## Screenshot

<img src="docs/screenshot.png" width="540" alt="Tomado">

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

This app offers two timer presets inspired by some research on effort regulation and structured break-taking.

### 🐇 Short Focus Mode (12 min + 3 min break)

Research suggests that people naturally tend to switch tasks approximately every 12 minutes (González & Mark, 2004; Mark et al., 2005). Biwer et al. (2023) compared short systematic breaks (12 min work / 3 min break), long systematic breaks (24 min work / 6 min break), and self-regulated breaks. Both systematic conditions reduced fatigue and improved concentration compared to self-regulated breaks. Notably, the short-interval condition showed favorable trends over the long-interval condition across most indicators, suggesting potential benefits of aligning break timing with natural task-switching rhythms.

### 🐢 Deep Focus Mode (35 min + 10 min break)

For cognitively demanding tasks requiring sustained attention, Ogut (2025) reviewed the literature on the Pomodoro Technique and proposed extended intervals of 35 minutes of focused work followed by 10-minute breaks. While this specific configuration awaits direct experimental validation, it is grounded in cognitive load theory and aims to support deeper engagement without premature interruption.

**References:**

- Biwer, F., Wiradhany, W., oude Egbrink, M. G. A., & de Bruin, A. B. H. (2023). Understanding effort regulation: Comparing 'Pomodoro' breaks and self-regulated breaks. *British Journal of Educational Psychology*, 93(S2), 353–367. https://doi.org/10.1111/bjep.12593
- González, V. M., & Mark, G. (2004). "Constant, constant, multi-tasking craziness": Managing multiple working spheres. *Proceedings of the SIGCHI Conference on Human Factors in Computing Systems*, 113–120. https://doi.org/10.1145/985692.985707
- Mark, G., González, V. M., & Harris, J. (2005). No task left behind? Examining the nature of fragmented work. *Proceedings of the SIGCHI Conference on Human Factors in Computing Systems*, 321–330. https://doi.org/10.1145/1054972.1055017
- Ogut, E. (2025). Assessing the efficacy of the Pomodoro technique in enhancing anatomy lesson retention during study sessions: A scoping review. *BMC Medical Education*, 25(1), 1440. https://doi.org/10.1186/s12909-025-08001-0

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
- The schedule applies **every day** — there is no weekday setting yet, so use ⌘⇧K to switch it off on days you are not on it.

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

## Requirements

- macOS 14.0 or later

## Installation

With [Homebrew](https://brew.sh):

```sh
brew install --cask SeaPants/tap/tomado
```

Or download `Tomado.zip` from the [latest release](https://github.com/SeaPants/Tomado/releases/latest) and move Tomado.app to your Applications folder.

**First launch**: Tomado is not notarized by Apple yet, so macOS blocks it once. Open it, then choose **Open Anyway** in System Settings → Privacy & Security.

To update: `brew upgrade --cask tomado`. Tomado tells you when a new version is out (Settings → General).

## Privacy

Your tasks and logs stay on your Mac. Tomado connects to the internet only to:

- ask GitHub once a day whether a new version is out (can be turned off in Settings → General)
- load the ics calendar URLs you add yourself

## Building from Source

1. Clone the repository
2. Open `Tomado.xcodeproj` in Xcode
3. Build and run (⌘R)

Logic tests: `sh Tests/run.sh`. They run without a window and do not touch your Tomado data.

## License

[MIT License](LICENSE)

---

# Tomado

macOS向けのミニマリストなポモドーロタイマー＆タスク管理アプリ。

> **Tomado** = **Toma**to + To**do** + **ma**rk**do**wn

## 設計思想

**本質に集中する。** 生産性ツールは邪魔にならないべき。アカウント不要、クラウド同期なし、余計な機能なし—あなたとタスクだけ。

- **シングルウィンドウ**: 必要な情報を一目で把握
- **キーボードファースト**: すべての操作にショートカット
- **研究ベース**: 認知科学に基づくタイマープリセット
- **階層タスク**: サブタスクで作業を自然に分割
- **優先度駆動**: 3段階（!, !!, !!!）でシンプルに判断
- **ローカルファースト**: データは手元に

## 機能

- **ポモドーロタイマー**: 作業・短い休憩・長い休憩のカスタマイズ可能なタイマー
- **時間割モード**: 絶対時刻ベースのポモドーロ。押した時刻ではなく時限表がフェーズを決める
- **タスク管理**: 優先度付き（!, !!, !!!）のシンプルなタスクリスト
- **タスクメモ**: タスク配下のインデント `-` 行を文脈メモとして保持
- **右クリックメニュー**: 行の中で名前変更・サブタスク追加（Enter で確定、Esc で取消）、メモの編集、タスクの複製（サブタスクも一緒に）
- **元に戻す**: タスクへの操作とサイクルのリセットは ⌘Z で戻せる
- **正確な作業時間**: タスクごとに実際に作業した時間を表示。スリープ中は数えず、休憩の終わりに席を外していれば、キーボードかマウスに触れるまで次の作業を始めない（設定でオフにできる）
- **作業の自動記録**: Tomado の起動中、前面にあるアプリ（名前と時間だけ。Mac の外には出さない）を記録する。選んだアプリは、ウィンドウのタイトルごとに分けて記録する（「画面収録」の許可が必要）。並行した作業は重ねて数えるので、1 時間に 3 件なら 3 時間になる。記録はそのまま残り、一度タスクに入れた作業は次から自動で入る。初期設定はオフ（設定 → 記録）
- **後回し**: ⌘L でタスクを同じ優先度の後ろ（サブタスクなら兄弟の後ろ）へ動かし、次のタスクを選ぶ。優先度の並びは崩れない
- **締切**: 題名を「1/15 レポート」「明日 レポート」のように日付で始めると締切になり、近づくと色で知らせる。「…」メニューから締切順に並べられる
- **振り返り**: ⌘⇧Y で、何に時間を使ったかを日・週ごとに見られる
- **通話中は静かに**: どこかのアプリがマイクを使っている間は、区切りを通知だけで知らせる。音は鳴らさず、休憩で画面を覆わない
- **メニューバーと全体ショートカット**: 残り時間をメニューバーに表示。⌃⌥P と ⌃⌥I はどのアプリからでも使える（どちらもオフにできる）
- **未完了に戻す**: 元の位置に戻る。完了済みのサブタスクがあれば、それも戻すか確認
- **サブタスク**: ドラッグ＆ドロップで階層的にタスクを整理。行の上に落とすとサブタスク化、行間のラインやリスト下端に落とすとその階層に引き上げ
- **自動カスケード**: 親タスク完了時に未完了サブタスクがあれば確認モーダル。最後のサブタスクを終えると親へ戻る（親の完了は自分で ⌘D）。それ以外は同じ親の次のサブタスク（無ければ一覧の先頭）へ自動遷移。選んでいたタスクは再起動しても覚えている
- **ビューモード**: 分離ビューと階層ビューを切り替え
- **ミニマルモード**: タイマーだけの小さな浮遊ウィンドウ。ドラッグ移動可、最前面固定オプション
- **厳格な休憩**: 休憩中に全画面オーバーレイ + ローテーションするウェルネス提示 + 長押しスキップ
- **クイックキャプチャ**: どのアプリからでも、集中を切らずに浮かんだ思考を記録 (⌘⇧I、ほかのアプリからは ⌃⌥I)。一覧の末尾に入る
- **今日の計画**: タイマーの下に今日を 15 分マスで表示（薄い色が計画、濃い色が実績）。サイドパネル (⌘⇧D) にタスクをドラッグして時間を割り当て、ブロックはドラッグで移動、下端で長さを変更、横に引きずり出すと削除。矢印で過去 30 日を見返せて、前回の残りはワンクリックで今日に置ける。オプションでカレンダーの予定を埋まりとして表示し、空き時間だけに計画できる。読む Mac のカレンダーはチェックで選べ、ics の URL も追加できる。表示する時間帯もあわせて 設定 → 計画 で選ぶ。計画の時刻になると切り替えを提案 (⌘J)。勝手には切り替えない
- **完了の演出**: 完了時にチェックと粒が弾ける。サブタスク付きのタスクや最後のサブタスクを終えたときは紙吹雪
- **キーボード操作**: すべての操作にショートカットキー対応
- **インポート/エクスポート**: Markdown 形式でクリップボード経由 (階層 + メモ対応)
- **多言語対応**: 英語・日本語に対応

## スクリーンショット

<img src="docs/screenshot-ja.png" width="540" alt="Tomado">

## キーボードショートカット

| ショートカット | 操作 |
|---------------|------|
| ⌘P | 再生/停止 |
| ⌘D | 現在のタスクを完了 |
| ⌘L | 現在のタスクを後回し |
| ⌘S | フェーズをスキップ |
| ⌘R | サイクルをリセット |
| ⌘⇧M | ミニマルウィンドウ切替 |
| ⌘⇧T | タイマープリセット切替 (🐇/🐢) |
| ⌘⇧K | 時間割モード切替 |
| ⌘⇧V | ビューモード切替 |
| ⌘⇧S | 優先度順にソート |
| ⌘⇧P | 最前面固定切替 |
| ⌘⇧I | クイックキャプチャ (集中を切らずに記録) |
| ⌘⇧D | 今日の計画パネル切替 |
| ⌘J | 計画中のタスクへ切り替え |
| ⌘Z / ⌘⇧Z | 元に戻す / やり直す |
| ↑ / ↓ | タスクを選ぶ（入力欄が空のとき） |
| ⌘, | 設定 |
| ⌘/ | ショートカットの一覧 |
| ⌃⌥P | どのアプリからでも再生/停止 |
| ⌃⌥I | どのアプリからでもクイックキャプチャ |
| ⌘⌫ | 完了タスクを削除 |
| ⌘⇧⌫ | すべてのタスクを削除 |
| ⌘⌥V | クリップボードからインポート |
| ⌘⌥C | クリップボードにエクスポート |
| Enter | タスク追加 (!!) |
| ⇧Enter | タスク追加 (!) |
| ⌘Enter | タスク追加 (!!!) |

## タスクの優先度

- `!` 低優先度（グレー）
- `!!` 中優先度（青）- デフォルト
- `!!!` 高優先度（赤）

## タイマープリセット

努力調節と休憩に関する研究に基づく2つのプリセットを用意しています。

### 🐇 ショートフォーカスモード（12分 + 3分休憩）

人は約12分ごとにタスクを切り替える傾向があります（González & Mark, 2004; Mark et al., 2005）。Biwer et al. (2023) は短い定期休憩（12分作業／3分休憩）と長い定期休憩（24分作業／6分休憩）、自己調整休憩を比較し、どちらの定期休憩も自己調整より疲労軽減・集中力向上に効果的だったと報告しています。特に短い間隔の方が多くの指標で良好な傾向を示しました。

### 🐢 ディープフォーカスモード（35分 + 10分休憩）

集中力を要するタスク向けに、Ogut (2025) はポモドーロ・テクニックの文献レビューを通じて35分作業＋10分休憩という拡張間隔を提案しています。この構成は認知負荷理論に基づき、中断による思考の分断を減らしながら深い集中を促すことを目指しています。

**参考文献：**

- Biwer, F., Wiradhany, W., oude Egbrink, M. G. A., & de Bruin, A. B. H. (2023). Understanding effort regulation: Comparing 'Pomodoro' breaks and self-regulated breaks. *British Journal of Educational Psychology*, 93(S2), 353–367.
- González, V. M., & Mark, G. (2004). "Constant, constant, multi-tasking craziness": Managing multiple working spheres. *Proceedings of the SIGCHI Conference on Human Factors in Computing Systems*, 113–120.
- Mark, G., González, V. M., & Harris, J. (2005). No task left behind? Examining the nature of fragmented work. *Proceedings of the SIGCHI Conference on Human Factors in Computing Systems*, 321–330.
- Ogut, E. (2025). Assessing the efficacy of the Pomodoro technique in enhancing anatomy lesson retention during study sessions: A scoping review. *BMC Medical Education*, 25(1), 1440.

## 時間割モード (⌘⇧K)

普通のポモドーロは「再生を押した時刻」が起点になります。**時間割モードはこれを反転させます**。時限表を渡しておけば、フェーズを決めるのは絶対時刻です。14:12 にアプリを開けば、すでに「3限の 2 セッション目」と表示されています。

時限表は設定画面で 1 行 1 コマ・24 時間表記で編集します（1 行に複数コマ書いても読むので、貼り付けで 1 行になっても大丈夫です）：

```
1  09:00-10:40
2  10:50-12:30
3  13:30-15:10
4  15:20-17:00
```

1 時限は**均等なセッション**（作業 + 休憩）に分割されるので、1 時限がちょうど N サイクル（休憩込み）になります。🐢 は設定したセッション数、🐇 はその倍を使うため、作業長・休憩長・サイクル長のいずれについても **🐇 × 2 = 🐢** が厳密に成り立ちます。既定の「1 時限 3 セッション・作業:休憩 = 4:1」なら、100 分の時限はこうなります：

| | 作業 | 休憩 | 1 サイクル | 1 時限あたり |
|---|---|---|---|---|
| 🐢 | 26:40 | 6:40 | 33:20 | × 3 = 100 分 |
| 🐇 | 13:20 | 3:20 | 16:40 | × 6 = 100 分 |

🐢 のセッション開始は必ず 🐇 のセッション開始でもあるので、粒度を切り替えても時間割からずれません（セッションの途中で切り替えると作業↔休憩が入れ替わることはあります）。

時限の最後の休憩はそのまま休み時間へつながります。10:33 に始まる 6:40 の休憩は 2 限が始まる 10:50 まで途切れず続き、昼休みも同じ扱いです。

補足：

- **再生/停止は「今このタスクに取り組んでいるか」** の意味になります。タスクの作業時間計測を制御するだけで、カウントダウンは常に壁時計に従い、区切りのチャイムも鳴ります。
- 時間割が動いている間、**スキップは無効**です（壁時計は飛ばせません）。
- **時間割の外**（始業前・終業後）では通常の 🐇/🐢 プリセットに戻るので、夜はこれまで通り使えます。
- **厳格な休憩**は 20 分を超える休み時間には全画面ロックを掛けません。昼休みは自由です。
- 時限表は**毎日**適用されます。曜日設定はまだないので、時間割のない日は ⌘⇧K で切ってください。

## インポート/エクスポート形式

Markdownチェックボックス形式を使用。優先度は末尾の `!` で指定。

**インポート形式：**

```markdown
- [ ] 中優先度のタスク
- [ ] 高優先度タスク !!!
- [x] 完了したタスク
  - [ ] サブタスク（インデント）
- [ ] メモ付きタスク
  - これはタスクの文脈メモ
  - 別の行のメモ
```

チェックボックスのないインデント `-` 行（または `>` 引用行）は親タスクのメモとしてインポートされます。

設定で「リスト形式を許可」を有効にすると：

```markdown
- チェックボックスなしのタスク
1. 番号付きリスト
* アスタリスクリスト
```

注: 「リスト形式を許可」をONにすると、インデントされた `-` 行はメモではなくサブタスクとしてインポートされます。メモ機能を使うにはOFFにしてください。

**エクスポート形式：**

```markdown
- [ ] タスク !!
  - [ ] サブタスク !!
- [x] 完了タスク !!!
- [ ] メモ付きタスク !!
  - 文脈メモ
```

※優先度マークはサブタスクにも出力されます（エクスポート→インポートで情報が落ちないようにするため）。メモはタスク配下のインデント `-` 行として出力されます。

インデントスタイル（スペース/タブ）は設定で変更可能。

## 動作環境

- macOS 14.0以降

## インストール

[Homebrew](https://brew.sh/ja/) で入れる:

```sh
brew install --cask SeaPants/tap/tomado
```

または、[最新のリリース](https://github.com/SeaPants/Tomado/releases/latest)から `Tomado.zip` をダウンロードし、Tomado.app をアプリケーションフォルダに移動する。

**初めて開くとき**: まだ Apple の公証を受けていないので、最初の 1 回は macOS に止められる。一度開いてから、システム設定 → プライバシーとセキュリティ で「このまま開く」を選ぶ。

更新は `brew upgrade --cask tomado`。新しい版が出ると Tomado が知らせる（設定 → 一般）。

## プライバシー

タスクも記録も Mac の中だけに保存する。インターネットにつなぐのは次のときだけ:

- 新しい版があるかを 1 日 1 回 GitHub に問い合わせる（設定 → 一般 でオフにできる）
- 自分で追加した ics カレンダーの URL を読み込む

## ソースからビルド

1. リポジトリをクローン
2. `Tomado.xcodeproj`をXcodeで開く
3. ビルドして実行（⌘R）

ロジックのテスト: `sh Tests/run.sh`（画面を出さず、手元の Tomado のデータにも触らない）

## ライセンス

[MIT License](LICENSE)
