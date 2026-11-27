# T3 Pet — Design

Date: 2026-11-24
Status: draft for approval

## Intent

T3 Code has no floating pet. The Codex desktop app has one: an animated companion that floats above other windows and shows the state of your chats (Running, Needs input, Ready, Blocked). The user wants the same thing for T3 Code, with feature parity, plus a view of Claude and Codex usage.

The main value: the user can work in other apps and see at a glance when a T3 thread waits for them, when agents run, and how close they are to their plan limits.

## Goals

1. A small animated pet that floats above all windows, also over full-screen apps and on all Spaces.
2. The pet shows the aggregate state of all T3 Code threads, with a different animation for each state.
3. A tray (opens on hover or click) lists the threads that need attention, sorted by priority.
4. Click a thread in the tray to open that thread in T3 Code.
5. Interchangeable pets. At least 3 built-in pets, and at least one of them is ASCII art. Users can add their own pets from a folder.
6. Usage for Claude and Codex in the tray: plan-limit bars (5-hour and weekly) and token/cost spend.

## Non-goals

- No replies, approvals, or prompts from the pet. The pet is read-only. (Codex "Quick Chat" parity is out of scope.)
- No Windows or Linux build.
- No changes to T3 Code itself. No write access to T3 Code data.
- No Codex `hatch-pet` style AI pet generator.
- No import of the Codex pet image format.

## Anti-goals (failure even if it works)

- The pet writes to, locks, or corrupts `statev2.sqlite`, or slows T3 Code down.
- The pet uses noticeable CPU or battery when idle (target: below 1% CPU at idle animation).
- The pet steals keyboard focus or blocks clicks on the app under it (except on its own visible pixels).
- The pet shows a wrong "all clear" state when the data source is broken. A broken source must show the Blocked/warning state, never Idle.
- The pet sends any user data to a network service other than the usage endpoints that the user's own CLIs already call.

## Constraints

- macOS 27 (Darwin 27), Apple Silicon. Swift 6 with Command Line Tools only. Xcode is NOT installed, so the build uses SwiftPM (`swift build`) and a script that wraps the binary into a `.app` bundle (Info.plist with `LSUIElement = true`, ad-hoc codesign).
- T3 Code (Beta) 0.1.11 is closed to us: no source. All T3 data comes from files on disk.
- The T3 schema is internal and can change with any T3 update.

## Approaches considered

1. **Native Swift app (chosen by the user).** AppKit `NSPanel` for the floating window, SwiftUI for the tray, system `libsqlite3` for reads. Small, low CPU, best macOS floating-window behavior. macOS only.
2. Electron + TypeScript. Same stack as T3 and a web UI, but ~150 MB and a full Chromium for a small pet. Rejected for size and idle cost.
3. Tauri. Small, web UI, but transparent click-through windows on macOS are less reliable, and agents make more errors in Rust. Rejected.

Data source, chosen: read `statev2.sqlite` read-only and poll each second. Rejected alternative: the T3 local server on `127.0.0.1:3773`. It needs auth and has no documentation.

## Data sources

### T3 thread state

File: `~/.t3/userdata/statev2.sqlite` (WAL mode). Open with `SQLITE_OPEN_READONLY` and `?mode=ro` URI. Do not use `immutable=1` (it ignores the WAL and gives stale data). Set a busy timeout (e.g. 250 ms). Poll each 1 s. Optionally watch the `-wal` file with a `DispatchSource` file watcher to poll sooner.

Relevant tables (observed 2026-11-24):

- `orchestration_v2_projection_threads`: `thread_id`, `project_id`, `title`, `archived_at`, `deleted_at`, `updated_at`, `payload_json`. `payload_json` has `lastVisitedAt`, `snoozedUntil`, `settledAt`, `lineage` (subagent threads have `lineage.relationshipToParent = 'subagent'`).
- `orchestration_v2_projection_runs`: `thread_id`, `status` (`queued`, `preparing`, `starting`, `running`, `waiting`, `completed`, `failed`, `interrupted`, `cancelled`), `requested_at`, `completed_at`.
- `orchestration_v2_projection_runtime_requests`: `thread_id`, `kind` (seen: `user_input`; the builder must also look for approval kinds), `status` (`pending`, `resolved`, `cancelled`).
- `projection_projects`: project names for the tray.

Per-thread state (highest wins):

| State | Rule |
|---|---|
| Needs input | the thread has a `pending` runtime request, or its latest run is `waiting` |
| Blocked | the latest run is `failed` and the thread was not visited after the run ended |
| Running | the latest run is in `queued`, `preparing`, `starting`, `running` |
| Ready | the latest run is `completed` and `completed_at > lastVisitedAt` (unread) |
| Idle | anything else |

Exclude archived, deleted, and snoozed (`snoozedUntil` in the future) threads.

Subagent threads (decided by Claude, to prevent a false "all clear"): a subagent's **needs input** and **running** states roll up to its root parent thread (`lineage.rootThreadId`). The parent row takes the higher of its own state and those, and shows "(subagent)" when the state comes from a child. A subagent's **ready** and **blocked** states do not roll up: its result goes to the parent agent, and users do not visit subagent threads, so these states would stay for ever. Subagents do not get their own tray rows.

T3 not running (decided by Claude): detect it with `~/.t3/userdata/server-runtime.json` (`pid`) and a `kill(pid, 0)` check. When T3 is not running, the pet shows a **Sleeping** state (idle animation with a "zzz" overlay, or the pet's `sleeping` clip) and the tray says "T3 Code is not running". This is a normal state, not Source error. If the read-only open fails because the WAL/`-shm` files are gone, retry with a plain read-only open, and treat it as Sleeping when T3 is not running.

Stale runs (decided by Claude): when T3 is not running, ignore `running`-type statuses. When T3 runs, a run in a running status with no thread `updated_at` change for more than 2 hours counts as Idle and gets a "stale?" label in the tray.

The tray sorts threads in this order: Needs input > Blocked > Ready > Running > Idle. The pet uses the same order, except that active work takes priority over Ready. This includes active work in a subagent of a visible thread. Two app states also apply: **Warning** (a usage limit is at 90% or more, shown as an overlay/accent, not replacing a thread state) and **Source error** (the database is missing or the schema check fails; show the Blocked animation and an explanation in the tray).

Schema guard: at start and after each failed query, check that the tables and columns above exist. If not, go to Source error. Never crash.

### Open a thread

T3 Code registers the `t3code://` URL scheme. The builder must find the route that opens a thread (inspect `app.asar` strings in `/Applications/T3 Code (Beta).app/Contents/Resources`, with `npx @electron/asar extract` into the scratch dir). If no thread route exists, fall back to activating T3 Code (`NSWorkspace.open` of the app) and document this.

### Usage: token and cost spend

Decided by the user: the pet scans the session logs itself, so the numbers are always current. (T3's own `usage-scan-cache-v11.json` updates only now and then; on 2026-11-24 it was a day old.)

- Sources: `~/.claude/projects/**/*.jsonl` (Claude Code transcripts; assistant messages carry `message.usage` with input, output, cache-creation, and cache-read tokens, plus `message.model`) and `~/.codex/sessions/YYYY/MM/DD/*.jsonl` (Codex rollouts; token-count events). The builder must confirm the exact fields from real files.
- Incremental scan: keep a cache in `~/Library/Application Support/T3Pet/usage-cache.json` with, per file, the byte offset, size, mtime, and running totals per day per model. Read only new bytes. Re-scan a file from 0 when its size gets smaller or its inode changes. Dedupe Claude records by message id + request id (Claude Code can write the same message more than once).
- Scan on a background queue each 60 s, and only files changed in the last 8 days. First scan of a large history must not block the UI; show "scanning…" until it ends.
- Price: per-token rates from `~/.t3/userdata/usage-model-rates.json` (LiteLLM-style keys: `input_cost_per_token`, `output_cost_per_token`, `cache_read_input_token_cost`, `cache_creation_input_token_cost`). Map model names to rate keys with a small alias table. Unknown model: count tokens, show cost as "—" for that part.
- Show tokens and USD for today and the last 7 days (local time zone), per provider (Claude, Codex).

### Usage: plan limits

- **Codex:** the newest `~/.codex/sessions/YYYY/MM/DD/*.jsonl` files contain `rate_limits` events with `primary` / `secondary` windows (used percent, window minutes, reset time). Use the newest non-null value. The latest file on this Mac has nulls, so "no data" must be a normal display state.
- **Claude:** Claude Code shows plan usage with `/usage`. It reads an Anthropic account usage endpoint with the OAuth token from the macOS Keychain (item `Claude Code-credentials`). The builder must confirm the endpoint and response shape. Poll at most each 5 minutes.
  - Token read (decided by Claude): run `/usr/bin/security find-generic-password -s "Claude Code-credentials" -w` as a subprocess. The Keychain prompt then belongs to the Apple-signed `security` tool, so "Always Allow" stays across pet rebuilds. The user accepts the prompt one time.
  - Keep the token in memory only. Never log it, never write it to disk.
  - Never refresh the token (a refresh can rotate the refresh token and sign Claude Code out). If the token is expired or the call returns 401, show "no data: open Claude Code to refresh" and try again at the next 5-minute poll.
  - If the user denies the Keychain prompt, show "no data" and stop Claude limit polls until the user picks "Retry Claude usage" in the menu.

Each limit shows: provider, window name (5-hour / weekly), percent bar, reset time. 90% or more turns on the Warning accent.

## The pet

### Window

- Borderless, transparent, non-activating `NSPanel` (`.nonactivatingPanel`), level `.floating` or higher, `collectionBehavior` = `.canJoinAllSpaces`, `.fullScreenAuxiliary`, `.stationary`.
- Clicks pass through transparent pixels. Only the pet sprite and its badge take clicks.
- Drag to move. The pet saves its position after a drop. At the end of a walk, it saves at most once every 30 seconds. It also saves any unsaved movement when it leaves Running. If its screen is gone, move it to the bottom right of the main screen.
- No Dock icon (`LSUIElement`). The paw menu includes Wander and Friend Visits.

### Interaction (parity with Codex where it fits a read-only pet)

- Hover or click: open the tray next to the pet. Click outside or Escape: close it.
- Right-click: menu with Hide pet, Choose pet, Pet size, Wander, Friend Visits, and a Call a Friend submenu (Surprise Me, Chase, Fight, Dance-Off, High-Five).
- Wander: the pet walks only in Running. The first walk can start about one second after the pet enters Running. The pet rests for 0.5 to 2 seconds between walks. When it leaves Running, it stops at once and plays the new state clip in place.
- The pet stays on the current screen. When the pointer comes near, the pet stops for 2 to 4 seconds before it tries again. A drop stops walks for two minutes. A thread that needs input stops the walk and starts the wave.
- While a thread runs, the pet shows `walk` during a trip and `running` at rest. If there is no `walk` clip, the pet shows `running` during the trip too.
- A small badge on the pet shows the count of threads in Needs input.
- Optional macOS notification when a thread enters Needs input (setting, default off; T3 already has notifications).
- Global shortcut to show/hide the pet: Option+Shift+P (configurable later).
- Reduce Motion (system setting): show one still frame per state. Wander and Friend Visits are off by default. Friend Visits is not available when Wander is off.

### Stunts and friend visits

- **Stunts:** after 20–40 seconds of eligible Wander, choose a random stunt. If there is more than one, do not repeat the last one for that pet. Play the clip once. Move horizontally if it has `travel`. Stop travel at the visible screen edge or a front-app window. Then resume Wander.
- **Visits:** after 3–5 minutes of eligible Wander, select a random other pet from the full library. If there is no other pet, do not schedule a visit. Start at the nearest edge with a clear path on the same display. The other pet uses a click-through panel at the main pet's level and its own scale. Align the pets at the ground line of their first `idle` frame.
- **Scenes:** chase (one lap each as leader), fight (two seconds of dust and stars, then `blocked`), dance-off (take turns, then both cheer), and high-five (walk, wave, spark, then cheer). A scene takes eight seconds, not including entry and exit. The friend goes off-screen, then its panel closes.
- **Stop rules:** stop at once on a state change out of Running, drag, an open tray, a warning, full-screen, or a display change. When Wander is off, stop all motion. When Friend Visits is off, stop a visit. If the pointer or a front-app window blocks a visit, close the friend panel at once. If a thread needs input, the main pet waves in place.
- **Manual visits:** right-click **Call a Friend** can start a random or chosen scene with another pet in any state, ignoring the post-drop pause. It does nothing while dragging, while full-screen, or if a visit is already playing. The visit stops on the next state change or if another stop rule applies.
- **Timing:** `T3PetCore` plans schedules, paths, and scene poses. AppKit uses one-shot timers between trips and a frame timer only during active motion. There is no motion timer when idle.

### Tray

```
+----------------------------------+
| NEEDS INPUT                      |
|  ! Fix login bug     · t3-pet    |
| BLOCKED                          |
|  x Deploy script     · orca      |
| READY                            |
|  * Write tests       · orca      |
| RUNNING (3)                      |
|  ~ Refactor API      · orca      |
|----------------------------------|
| Claude  5h  [#######---] 68% 3:10|
|         wk  [###-------] 31%     |
| Codex   5h  no data              |
| Spend today: Claude $4.10  Codex $1.20 |
+----------------------------------+
```

Each row: state icon, thread title, project name, age. Click a row: open the thread in T3 and close the tray. Long lists scroll; Running collapses to a count after 5 rows.

### States and animations

Each pet has one animation per state:

| Pet state | Meaning | Animation idea |
|---|---|---|
| sleeping | T3 Code is not running | eyes closed, zzz |
| idle | nothing to do | slow breathing, blink, sleep after 10 min |
| running | at least one agent works | fast, busy (typing, running) |
| needs_input | a thread waits for the user | wave / jump, attention loop |
| ready | unread finished work | happy, celebrate, then calm loop |
| blocked | failed run or source error | sad / dizzy |
| warning | usage ≥ 90% (overlay) | sweat drop or tint |

Transitions: play a one-shot `enter` clip if the pet defines one, else cut directly.

## Interchangeable pets

A pet is a folder. Built-in pets ship in the app bundle. User pets go in `~/Library/Application Support/T3Pet/pets/<pet-id>/`. The app reloads the folder when it changes.

`pet.json`:

```json
{
  "id": "byte-cat",
  "name": "Byte the Cat",
  "kind": "sprite",            
  "size": [64, 64],
  "scale": 2,
  "wander": { "speed": 120, "pauseMin": 0.2, "pauseMax": 0.8 },
  "stunts": ["kick"],
  "states": {
    "idle":        { "frames": "idle.png",    "count": 4, "fps": 4,  "loop": true },
    "running":     { "frames": "run.png",     "count": 6, "fps": 12, "loop": true },
    "needs_input": { "frames": "wave.png",    "count": 4, "fps": 8,  "loop": true },
    "ready":       { "frames": "happy.png",   "count": 6, "fps": 10, "loop": true },
    "blocked":     { "frames": "sad.png",     "count": 2, "fps": 2,  "loop": true },
    "warning":     { "frames": "sweat.png",   "count": 2, "fps": 4,  "loop": true },
    "kick":        { "frames": "kick.png",    "count": 6, "fps": 12, "loop": false, "travel": 60 }
  }
}
```

- `kind: "sprite"`: each state is a horizontal PNG strip of `count` frames of `size` pixels. Nearest-neighbor scaling for pixel art.
- `kind: "ascii"`: each state is a text file with frames split by a line `---`. Rendered in a monospaced font with the pet's `color` (or per-state color). Each state also allows an inline `"frames": ["...", "..."]` array.
- Missing states fall back: warning → current state; ready → idle; blocked → idle; needs_input → running.
- `wander` is optional. Speed limits are 10–300 points per second. Pause limits are 0–30 seconds. If `pauseMax` is below `pauseMin`, set it to `pauseMin`. The default speed is 40 points per second at Small. Default pauses are 0.5–2 seconds.
- `stunts` and `travel` are optional. `stunts` lists non-looping clips by name. Log and ignore a name that does not refer to a valid clip. `travel` is horizontal speed in points per second; the default is `0`. Additional state names are permitted. `fight` and `dance` can replace the standard clips in their scenes.
- Bad pet files: skip the pet, log a reason, show it in the Choose pet menu as disabled with the reason.

### Built-in pets (original art only, no copies of existing characters)

1. **Byte** — a pixel-art cat (sprite).
2. **Blob** — a pixel-art slime (sprite).
3. **Tee** — an ASCII-art creature made of terminal characters (ascii). Required by the user.

## Build and delivery

- Repo: `~/t3-pet` (git). SwiftPM package with a library target (`T3PetCore`: data sources, state rules, pet loading) and an executable target (`T3Pet`: AppKit/SwiftUI).
- `scripts/bundle.sh` builds `T3Pet.app` (Info.plist, icons, built-in pets, ad-hoc signature).
- Launch at login uses `SMAppService.mainApp`.
- Tests: run `scripts/test.sh`. The tests use SQLite, JSON, and JSONL fixtures for state rules, usage, and pet manifests. Motion tests use fixed clocks and seeded random generators.

## Who builds it

- **Codex agent** (via T3 delegation, worktree in `~/t3-pet`): writes the app and the tests, task by task from the plan.
- **Antigravity / Gemini agent:** makes the original sprite art for Byte and Blob and the ASCII frames for Tee, then reviews the Codex code against this design.
- **Claude (me):** writes the plan, gives the tasks, checks each result, joins the art and the app, and runs the final verification.

## Left to the builder

- The `t3code://` route for a thread.
- The exact layout of the usage cache and the Claude usage endpoint.
- Approval request kinds in `runtime_requests`.
- Animation timing details, tray styling, and app icon.
