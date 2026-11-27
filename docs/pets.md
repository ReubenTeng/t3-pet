# Custom Pets for T3 Pet

T3 Pet has seven built-in pets. You can add a sprite or ASCII pet to the user pets folder.

## Where User Pets Live

Place each custom pet in its own subfolder at:

```text
~/Library/Application Support/T3Pet/pets/<id>/
```

You can also open this directory directly from the T3 Pet menu bar icon via **Open Pets Folder**.

- T3 Pet watches this folder and reloads pets automatically when files change.
- If a user pet has the same `id` as a built-in pet, the user pet replaces it. Refer to the table for the built-in IDs.
- If a pet folder has an invalid manifest or missing/malformed assets, T3 Pet skips it, logs the reason, and displays it as disabled (with the error reason) in the **Choose Pet** menu.

## Folder Structure

Every pet folder must contain a `pet.json` manifest plus the frame files referenced by its states.

Sprite pet example:

```text
my-cat/
  pet.json
  idle.png
  running.png
  needs_input.png
  ready.png
  blocked.png
  warning.png
  sleeping.png
  walk.png
```

ASCII pet example:

```text
my-term/
  pet.json
  idle.txt
  running.txt
  needs_input.txt
  ready.txt
  blocked.txt
  warning.txt
  sleeping.txt
```

## `pet.json` Manifest Format

### Sprite Pet Example

```json
{
  "id": "byte",
  "name": "Byte",
  "kind": "sprite",
  "size": [32, 32],
  "scale": 2,
  "states": {
    "idle":        { "frames": "idle.png",        "count": 4, "fps": 4,  "loop": true },
    "running":     { "frames": "running.png",     "count": 6, "fps": 10, "loop": true },
    "needs_input": { "frames": "needs_input.png", "count": 4, "fps": 8,  "loop": true },
    "ready":       { "frames": "ready.png",       "count": 6, "fps": 10, "loop": true },
    "blocked":     { "frames": "blocked.png",     "count": 2, "fps": 3,  "loop": true },
    "warning":     { "frames": "warning.png",     "count": 2, "fps": 4,  "loop": true },
    "sleeping":    { "frames": "sleeping.png",    "count": 2, "fps": 2,  "loop": true },
    "walk":        { "frames": "walk.png",        "count": 6, "fps": 10, "loop": true }
  }
}
```

### ASCII Pet Example

```json
{
  "id": "tee",
  "name": "Tee",
  "kind": "ascii",
  "size": [96, 84],
  "scale": 1,
  "color": "#7CFC9A",
  "states": {
    "idle":        { "frames": "idle.txt",        "count": 4, "fps": 4,  "loop": true },
    "running":     { "frames": "running.txt",     "count": 6, "fps": 10, "loop": true },
    "needs_input": { "frames": "needs_input.txt", "count": 4, "fps": 8,  "loop": true, "color": "#FFB020" },
    "ready":       { "frames": "ready.txt",       "count": 6, "fps": 10, "loop": true },
    "blocked":     { "frames": "blocked.txt",     "count": 2, "fps": 3,  "loop": true, "color": "#FF5A5A" },
    "warning":     { "frames": "warning.txt",     "count": 2, "fps": 4,  "loop": true },
    "sleeping":    { "frames": "sleeping.txt",    "count": 2, "fps": 2,  "loop": true }
  }
}
```

### Top-Level Fields

| Field | Required | Type | Description |
|---|---|---|---|
| `id` | Yes | string | Unique pet identifier (typically matches the folder name). |
| `name` | Yes | string | Display name shown in the **Choose Pet** menu. |
| `kind` | Yes | `"sprite"` or `"ascii"` | Renderer type. Unknown values fail validation. |
| `size` | Sprite: yes; ASCII: optional | `[width, height]` | For `sprite`, pixel dimensions of a single frame (e.g. `[32, 32]`). For `ascii`, optional base canvas size in points. |
| `scale` | Optional | integer | Base display scale multiplier applied to `size` before the user's Small (1x), Medium (1.5x), or Large (2x) setting. Defaults to `1`. |
| `color` | Optional | hex string | Default foreground color for `ascii` pets (e.g. `"#7CFC9A"`). |
| `states` | Yes | object | Map of state keys to clip specifications. `idle` is required. |
| `wander` | Optional | object | `speed`: 10–300 points per second. `pauseMin` and `pauseMax`: 0–30 seconds. If the maximum is below the minimum, T3 Pet raises it to the minimum. Defaults: 40 points per second at Small, 0.5 seconds, and 2 seconds. An explicit speed is the same at all sizes. |
| `stunts` | Optional | string[] | Names from `states` that have `"loop": false`. T3 Pet logs and ignores missing or invalid clips. |

### Per-State Clip Fields (`states.<state>`)

| Field | Required | Type | Description |
|---|---|---|---|
| `frames` | Yes | string or string[] | Relative filename (PNG strip for `sprite`, `.txt` file for `ascii`), or an inline array of frame strings for `ascii` pets. |
| `count` | Sprite: yes; ASCII: optional | integer | Number of frames in the clip. For `sprite`, must match `imageWidth / size[0]`. |
| `fps` | Yes | number | Playback frame rate (e.g. `4` for slow idle, `10`–`12` for active running). |
| `loop` | Yes | boolean | If `true`, loops continuously; if `false`, holds on the final frame. |
| `color` | Optional | hex string | Optional per-state foreground color override for `ascii` pets (e.g. `"#FFB020"` for `needs_input`, `"#FF5A5A"` for `blocked`). |
| `travel` | Optional | number | Horizontal speed during a stunt, in points per second. With `0` or no value, the pet stays in place. Negative values act as `0`. |

## Sprite Strip Rules (`kind: "sprite"`)

- Each state clip is a **horizontal PNG strip** with an **alpha channel** (transparent background).
- Image dimensions must be exact:
  - `pixelWidth == count * size[0]`
  - `pixelHeight == size[1]`
- Frames are drawn with **nearest-neighbor scaling** (`interpolationQuality = .none`) so pixel art stays razor sharp.
- Clicks pass through pixels with alpha `< 0.1`, so keep the background completely transparent (`alpha = 0`).
- **Design tips:**
  - Add a **1 px dark outline** around the entire silhouette and floating icons (`!`, sweat drops, sparkles, `zZz`) so the pet stays readable on both light and dark desktop wallpapers.
  - Keep palettes compact (12 colors or fewer) for crisp pixel-art contrast.
  - For the optional `walk` clip, draw the pet from the side, facing right. T3 Pet mirrors the frames when the pet moves left. Do not add text that reads backward in the mirror image.

## ASCII Rules (`kind: "ascii"`)

- Frames are rendered in a monospaced font using the clip's `color`, or the pet's top-level `color` if not set.
- You can supply frames in either of two ways:
  1. **Text file** (e.g. `"frames": "idle.txt"`): separate frames with a line containing only `---`:
     ```text
       (o.o)
     ---
       (-.-)
     ```
     Each frame's trailing newline is trimmed; inner lines and spacing are preserved.
  2. **Inline array** in `pet.json`:
     ```json
     "idle": { "frames": ["(o.o)", "(-.-)"], "count": 2, "fps": 2, "loop": true }
     ```
- **Formatting rules:**
  - Keep every frame within a state at the **same line count** and **same maximum line width** (pad with spaces) so the animation does not jitter horizontally or vertically.
  - **Do not use tabs** (`\t`); use spaces only so alignment is identical across monospaced fonts.
  - Keep frames compact (the built-in **Tee** pet uses 7 lines by 14 columns).

## States and Fallback Rules

T3 Pet recognizes the following state keys:

| State | Meaning |
|---|---|
| `idle` | Nothing needs attention (required for all pets). |
| `running` | At least one T3 agent is actively working. |
| `needs_input` | A thread is waiting on user input or approval. |
| `ready` | Completed work is unread. |
| `blocked` | A run failed or the T3 data source returned an error. |
| `warning` | Usage plan limit is at 90% or higher (played periodically as an alert). |
| `sleeping` | T3 Code is not running. |
| `walk` | Optional sprite clip for movement while an agent is working. |
| `enter` | Optional one-shot transition clip played when switching states (`"loop": false`). |
| `fight` | Optional clip the pet uses at the start of a fight during a friend visit. |
| `dance` | Optional clip the pet uses when it is its turn to dance during a friend visit. |

Only `idle` is strictly required. If a pet omits any other state, T3 Pet falls back as follows:

| Missing state | Fallback |
|---|---|
| `warning` | Keeps the current state's clip (and draws a small yellow `!` overlay) |
| `needs_input` | `running` (then `idle` if `running` is also missing) |
| `ready` | `idle` |
| `blocked` | `idle` |
| `sleeping` | `idle` |
| `running` | `idle` |
| `walk` | `running` (then `idle`) during Wander, `idle` during a friend visit |
| `enter` | Cuts directly to the target state |

> If macOS **Reduce Motion** is enabled, T3 Pet renders frame `0` of the active state without animating.

## Stunts and Friend Visits

- During Wander, the pet can play a stunt every 20–40 seconds. With more than one stunt, it does not play the same one twice in a row. For sprite art, draw `travel` stunts facing right. T3 Pet mirrors them when the pet faces left.
- During Wander, another pet can visit every 3–5 minutes. The pets chase, fight, dance, or give each other a high-five. To start a random or specific scene, right-click the pet and select **Call a Friend**. A visit does not play while the pet needs input. When a pet has no `fight` or `dance` clip, it uses `walk` or `ready`, respectively. If those clips are missing, it uses `idle`.
- Put the feet at the same height in each standing clip. T3 Pet uses the first `idle` frame to align pets of different sizes.
- To trigger a friend visit from a script, post the `dev.t3pet.T3Pet.callFriend` distributed notification with an optional scene name (`chase`, `fight`, `dance`, `highFive`, or empty for random) as its object. To inspect friend visit decisions in Console or `/usr/bin/log`, enable `defaults write dev.t3pet.T3Pet friendDebug -bool true` (or launch with `T3PET_FRIEND_DEBUG=1`) and filter by subsystem `dev.t3pet.T3Pet`, category `friend`.

![Friend effects: dust, sparks, and hearts](../Sources/T3Pet/Resources/FriendEffects.png)

## Built-in Pets

| Pet | ID | Preview |
|---|---|---|
| Byte, the cat | `byte` | [Contact sheet](pets-preview.png) |
| Blob, the slime | `blob` | [Contact sheet](pets-preview.png) |
| Tee, the ASCII creature | `tee` | [Plain-text sheet](pets-preview-tee.txt) |
| Dunk, the basketball bunny | `dunk` | [Contact sheet](pets-preview-dunk.png) |
| Kick, the soccer penguin | `kick` | [Contact sheet](pets-preview-kick.png) |
| Ace, the tennis shiba | `ace` | [Contact sheet](pets-preview-ace.png) |
| Shred, the skateboard raccoon | `shred` | [Contact sheet](pets-preview-shred.png) |

To make the built-in art again, run `python3 scripts/art/make_pets.py`.
