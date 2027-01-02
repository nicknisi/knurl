---
title: Bindings & Actions
description: Key names, chords, mouse actions, light actions, camera actions, system actions, and exec safety rules.
---

Every entry in `au05.keys`, `au05.apps.<app>`, `mx4.keys`, and `mx4.apps.<app>` maps an **input** string to an **action** string.

When you hold down a shortcut and switch focus to another window, Knurl remembers the keys it pressed and releases the original keys cleanly on key-up.

## Keyboard keys and chords

Key names correspond to physical US keyboard positions (USB HID usage codes), not localized layout text:

- **Letters & digits:** `a` through `z`, `0` through `9`
- **Function keys:** `f1` through `f20`
- **Navigation & editing:** `enter`, `esc`, `backspace`, `tab`, `space`, `home`, `end`, `delete`, `pageup`, `pagedown`, `up`, `down`, `left`, `right`
- **Punctuation:** `minus`, `equal`, `leftbracket`, `rightbracket`, `backslash`, `semicolon`, `quote`, `grave`, `comma`, `period`, `slash`
- **Modifiers:** `ctrl`, `shift`, `alt`, `meta`, `rightctrl`, `rightshift`, `rightalt`, `rightmeta`
  - On macOS, `alt` is **Option** and `meta` is **Command**.
  - On Linux, `meta` is **Super**.

### Chords and portable `mod`

Join modifiers and a final key with `+`, such as `ctrl+shift+p` or `mod+leftbracket`:

- **Input chords** (AU05 keys) must order modifiers as: `ctrl`, `shift`, `alt`, `meta`, `rightctrl`, `rightshift`, `rightalt`, `rightmeta`.
- **Output-only `mod`** automatically resolves to **Command** (`meta`) on macOS and **Ctrl** (`ctrl`) on Linux so one dotfile works across both operating systems.
- **`fn`** is a standalone output action only (it cannot be combined as a chord prefix).

## Mouse actions

| Action | Behavior |
| --- | --- |
| `middleclick` | Synthesize middle mouse button click |
| `backclick` | Synthesize browser/mouse Back click |
| `forwardclick` | Synthesize browser/mouse Forward click |
| `wheelup`, `wheeldown` | Emit vertical scroll tick |
| `scrollleft`, `scrollright` | Emit horizontal scroll tick |

Wheel inputs and directional gesture inputs are emitted as momentary taps rather than held keys.

## Light actions

Target any saved alias from your `lights` section, or `all`:

| Action | Behavior |
| --- | --- |
| `light:all:toggle` | Toggle all saved lights |
| `light:<alias>:toggle` | Toggle one saved light |
| `light:<alias\|all>:on` | Turn on |
| `light:<alias\|all>:off` | Turn off |
| `light:<alias\|all>:brightness:<1..100>` | Set brightness percentage |
| `light:<alias\|all>:temperature:<2900..7000>` | Set color temperature in Kelvin |

`knurl check` rejects light actions referencing an alias that does not exist in `lights`.

## Camera actions

Target configured scenes and overlays in your `camera` section:

| Action | Behavior |
| --- | --- |
| `camera:scene:<name>` | Switch to a named scene |
| `camera:scene:next` | Cycle to the next scene alphabetically |
| `camera:scene:none` | Return to default camera view |
| `camera:overlay:<name>:toggle` | Toggle an overlay layer |
| `camera:overlay:<name>:on` / `off` | Enable or disable an overlay layer |
| `camera:overlay:clear` | Hide all active overlays |
| `camera:background:toggle` | Toggle background between `blur` and `none` |
| `camera:background:<none\|blur\|color\|image>` | Switch background mode |
| `camera:fallback:<toggle\|on\|off>` | Toggle built-in camera fallback |
| `camera:preview` | Open the native macOS camera preview window |

## System and custom executable actions

| Action | Behavior |
| --- | --- |
| `none` | Suppress the input completely |
| `mic` | Select the AU05 as the system default microphone |
| `missioncontrol` | Open Mission Control (macOS) |
| `exec:<program>` | Execute a trusted binary by absolute path or `PATH` name |

### Security notes for `exec:`

- `exec:` runs the program directly with **no shell**, **no arguments**, and **no tilde (`~`) expansion**.
- The input loop waits up to **2 seconds** for the executable, so keep scripts fast or fork background work inside your script.
- Prefer absolute paths because desktop login sessions often have a minimal `PATH`.
- **Only load configuration files you trust.** `knurl-gui` and `knurl check` never run `exec:` actions.
