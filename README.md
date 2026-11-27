# T3 Pet

A small animated pet that floats above your windows and shows the state of your [T3 Code](https://github.com/pingdotgg/t3code) threads. It also shows your model usage.

![Pets](docs/pets-preview.png)

## Built-in pets

- **Byte:** pixel cat.
- **Blob:** pixel slime.
- **Tee:** ASCII creature.
- **Dunk:** [basketball bunny](docs/pets-preview-dunk.png).
- **Kick:** [soccer penguin](docs/pets-preview-kick.png).
- **Ace:** [tennis shiba](docs/pets-preview-ace.png).
- **Shred:** [skateboard raccoon](docs/pets-preview-shred.png).

## What it shows

The pet shows the most important state of all your threads:

| State | Meaning |
|---|---|
| Needs input | A thread waits for your answer or approval. A red badge shows the count. |
| Blocked | A run failed, and you did not open the thread after the failure. |
| Ready | A run finished, and you did not open the thread after it finished. |
| Running | An agent works. |
| Idle | Nothing needs you. |
| Sleeping | T3 Code is not running. |

Hover over the pet or click it to open the tray. The tray lists the threads that need you, and it shows:

- the Claude and Codex plan limits (5-hour and weekly), with the reset time
- the token spend for today and for the last 7 days, with one bar for each day, for each provider that is turned on in T3 Code (Claude and Codex from their logs, Gemini CLI from its logs, and all other providers, for example Antigravity, from the T3 database)
- the total cost of each thread and the three highest thread costs in the last 7 days
- an orange `ctx` marker when a running or waiting thread uses 80% or more of its context window

Click a thread in the tray to open it in T3 Code.

The pet walks on its screen only while an agent is working. When a thread needs input, the pet stops and waves. If there is an unread result and no active work, the pet celebrates in place. Unread results stay at the top of the tray unless there is an item with higher priority.

## Install

Requirements: macOS 15 or later, and Command Line Tools for Xcode 27.2 or later.

1. Build the app:

   ```sh
   scripts/bundle.sh
   ```

2. Move `build/T3Pet.app` to `/Applications`.
3. Open the app. A paw icon appears in the menu bar.
4. To start the pet when you log in, select **Launch at Login** in the paw menu.

### Claude plan limits

The pet reads your Claude Code login from the macOS Keychain with `/usr/bin/security`. At the first read, macOS asks for permission. Click **Always Allow**. The pet keeps the token in memory only, and it never refreshes the token.

If the token is expired, the tray shows "open Claude Code to refresh". Use Claude Code one time, then select **Retry Claude Usage** in the paw menu.

## Use

- **Show or hide the pet:** press Option+Shift+P, or use the paw menu.
- **Open the next waiting thread:** press Option+Shift+O to open the thread that has waited the longest.
- **Move the pet:** drag it. The pet saves its position and stays there for two minutes.
- **Let the pet walk:** with **Wander** on, the pet can start walking about one second after it enters Running. It rests for 0.5 to 2 seconds between walks. If the pointer comes near, it stops for 2 to 4 seconds before it tries again.
- **Window avoidance:** the pet looks for a destination outside the front app's windows. If no candidate is clear, it uses the one with the least overlap. A maximized window does not stop a walk. A full-screen window does.
- **Let a friend visit:** with **Wander** and **Friend Visits** on, another pet can visit every 3 to 5 minutes while an agent works. The friend can come from your own pets or from the built-in pets. To call a friend, right-click the pet and select **Call a Friend** (**Surprise Me**, **Chase**, **Fight**, **Dance-Off**, or **High-Five**). An automatic visit needs a clear path. A manual visit can play over windows, but it stops if the pet needs input.
- **Keep the pet in one place:** turn off **Wander** in the paw menu. With macOS Reduce Motion on, **Wander** is off by default.
- **Change the pet or its size:** use the paw menu, or right-click the pet.
- **Notifications:** select **Notify When Input Needed** in the paw menu to get a notification when a thread starts to wait for you.
- **Limit warnings:** the pet warns you when Claude or Codex reaches 90% of a limit. To stop these warnings, turn off **Notify When Limits Are High**.
- **Run results:** turn on **Notify When Runs Finish** to get a notification when a run finishes or fails. Click the notification to open the thread.

## Make your own pet

Put a pet folder in `~/Library/Application Support/T3Pet/pets/<id>/`. A pet can use PNG sprite strips or ASCII text frames. Refer to [docs/pets.md](docs/pets.md) for the format.

To change how your pet moves, add these optional fields to `pet.json`:

| Field | Use |
|---|---|
| `wander` | Set `speed` (10–300 pt/s), `pauseMin`, and `pauseMax` (0–30 seconds). The defaults are 40 pt/s at Small and 0.5–2 seconds. |
| `stunts` | List keys from `states`, for example `["kick", "backflip"]`. Each stunt must have `"loop": false`. During Wander, the pet can play a stunt every 20–40 seconds. |
| `states.<stunt>.travel` | Set horizontal speed in points per second. Leave it out or set it to `0` to play in place. |
| `states.fight`, `states.dance` | Supply special clips for friend visits. If you omit them, the pets use their usual clips. |

With macOS Reduce Motion on, **Friend Visits** is off by default.

## Debug wandering

Quit T3 Pet. Start it with logging on, then read the log:

```sh
open /Applications/T3Pet.app --args -wanderDebug YES
log stream --level info --predicate 'subsystem == "dev.t3pet.T3Pet" AND category == "wander"'
```

The log shows why a walk, stunt, or visit did not start or stopped early. It does not show thread titles, tokens, or paths. Start the app without `-wanderDebug` to turn logging off.

## Data and privacy

The pet only reads these files. It never writes to them:

- `~/.t3/userdata/statev2.sqlite` (thread state, opened read-only)
- `~/.t3/userdata/server-runtime.json` (to find out if T3 Code runs)
- `~/.t3/userdata/usage-model-rates.json` (model prices)
- `~/.claude/projects/**/*.jsonl` and `~/.codex/sessions/**/*.jsonl` (token counts and Codex limits)
- `~/.gemini/tmp/*/chats/session-*.jsonl` (Gemini CLI token counts)
- `~/.t3/userdata/settings.json` (only the provider ids, names and on/off values, to find the providers that are turned on)

The pet keeps its own data in `~/Library/Application Support/T3Pet/`. Its only network call is to the Claude usage endpoint, with your own Claude Code token.

T3 Pet reads internal T3 Code files. A T3 Code update can change them. If the format changes, the pet shows the Blocked state and an explanation in the tray.

## Development

```sh
scripts/test.sh                 # run the tests (do not use plain `swift test`; see the script)
swift run T3Pet --dump-state    # print the thread states and exit
swift run T3Pet --dump-usage    # print the token spend and exit
swift run T3Pet --dump-limits --no-claude   # print the plan limits without the Keychain
```

Other development switches:

- `--state-db <path>`: read a test database, not the real one.
- `--no-claude` or `T3PET_NO_CLAUDE=1`: do not read the Claude Keychain item.

The design is in `docs/superpowers/specs/2026-11-24-t3-pet-design.md`.
