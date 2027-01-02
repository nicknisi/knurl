---
title: CLI Reference
description: Complete command guide for knurl, including global flags, config selection, output formatting, and every subcommand.
---

Run `knurl` with no arguments to print the short command guide. Every public subcommand accepts `--help` and `-h` (or `knurl help <command>`) without touching hardware or the network.

## Global flags and conventions

- `-h`, `--help` - Show usage for `knurl` or a subcommand.
- `-V`, `--version` - Print `knurl <version>`.
- `--config FILE` - Pass immediately after `run`, `check`, `desktop`, `lights`, or `camera` to target a specific JSON config instead of `$XDG_CONFIG_HOME/knurl/config.json` (default `~/.config/knurl/config.json`). `run`, `check`, and `desktop` also accept a bare `FILE` positional argument.
- **Plain output:** ANSI colors are disabled automatically when stdout is not a TTY, when `NO_COLOR` is set, or when `TERM=dumb`.
- **Typo hints:** Unknown commands suggest a close match when unambiguous, without running the guess for you.

## Desk management

### `knurl run [FILE]`

Start the input and camera manager in the foreground. Press `Ctrl+C` to release devices and exit cleanly.

- Without `FILE` in an interactive terminal, Knurl offers first-time setup prompts when an unconfigured AU05 or Bluetooth MX Master 4 connects.
- With an explicit `FILE` or in non-interactive sessions, setup prompts are off and only configured devices are managed.
- Automatically reloads saved changes to the config file and reconnects devices across unplug/replug or sleep/wake.

### `knurl desktop [FILE]`

Start the menu bar icon (macOS) or optional StatusNotifierItem tray (Linux) along with its manager.

- Do not run `knurl run` and `knurl desktop` simultaneously; stop any foreground `knurl run` with `Ctrl+C` first.
- On Linux, requires `knurl-tray` and an AppIndicator-compatible tray host (KDE, Waybar, GNOME with AppIndicator).

### `knurl mic`

Switch the system default microphone input to the Ulanzi AU05. Does not toggle mute or record audio. Individual apps can still override the system default.

## Elgato Key Lights

### `knurl lights [--config FILE] [NAME | all] [COMMAND]`

Control saved Elgato Key Lights over your local network. Omit `NAME` to target all saved panels. Output is formatted text in a terminal and JSON when piped.

| Command | Description |
| --- | --- |
| `knurl lights` | Print status for saved lights, or offer interactive discovery if none are saved |
| `knurl lights [NAME] status` | Query power, brightness, and approximate Kelvin |
| `knurl lights [NAME] toggle` | Turn all targeted lights on if any reachable light is off; otherwise turn them off |
| `knurl lights [NAME] on` / `off` | Turn targeted lights on or off |
| `knurl lights [NAME] brightness N` | Set brightness (`1` to `100` percent) |
| `knurl lights [NAME] temperature K` | Set color temperature (`2900` to `7000` Kelvin) |
| `knurl lights discover` | Print discovered panels as private JSON without writing config |

## Knurl Camera

### `knurl camera [--config FILE] [COMMAND]`

Manage virtual camera sources, Scene Studio settings, and extension setup.

| Command | Description |
| --- | --- |
| `knurl camera list` | List physical cameras and private IDs without opening capture (default; JSON when piped) |
| `knurl camera use NAME [NAME ...]` | Replace the ordered source allowlist using unambiguous names or IDs |
| `knurl camera on` / `off` | Enable or disable the camera bridge in the manager (preserves sources) |
| `knurl camera clear` | Reset the entire `camera` section (sources, fallback, scenes, overlays, and per-camera settings) |
| `knurl camera fallback on\|off\|toggle` | Toggle built-in laptop camera fallback when priority sources are absent |
| `knurl camera scene NAME\|next\|none` | Activate a scene, cycle to the next scene, or return to default |
| `knurl camera overlay toggle\|on\|off NAME` | Toggle or set an overlay layer (`knurl camera overlay clear` removes active overlays) |
| `knurl camera background MODE\|toggle` | Set background (`none`, `blur`, `color`, `image`, or `toggle` between blur and none) |
| `knurl camera controls [ID]` | Print hardware UVC controls and valid ranges as JSON (macOS) |
| `knurl camera preview` | Open the native live preview window (macOS) |
| `knurl camera run` | Run a foreground camera bridge for diagnostics, even when automatic mode is off |
| `knurl camera install` / `uninstall` | Request macOS Core Media I/O Camera Extension setup or removal |

## Diagnostics & Startup

### `knurl check [FILE]`

Validate JSON structure, key/action names, hardware ranges, and light/camera targets without touching hardware. Exits `0` when valid and prints diagnostics to stderr otherwise.

### `knurl login [status | on | desktop | off]`

Manage your user account's login startup file (`~/Library/LaunchAgents/com.github.nicknisi.knurl.plist` on macOS, `$XDG_CONFIG_HOME/autostart/knurl.desktop` on Linux).

- `status` (default) - Print whether login startup is enabled and its file path.
- `on` - Launch `knurl run` at login using your validated default config.
- `desktop` - Launch `knurl desktop` (menu bar / tray + manager) at login.
- `off` - Remove Knurl's login file.

### `knurl app`

Print the active foreground application identifier for use under `apps`:

- **macOS:** Bundle identifier (for example, `com.apple.Terminal`).
- **Linux (X11):** Process `comm` name via `xdotool`.
- **Linux (Wayland):** Output of the executable pointed to by `KNURL_APP`.

Tip: run `sleep 3; knurl app` and switch to your target window during the countdown.

### `knurl monitor [au05 | mx4]`

Capture the AU05 (default) or MX Master 4 exclusively and print observed input names and foreground app IDs without firing bindings. Stop any running manager first; press `Ctrl+C` to release the device.

### `knurl probe`

Perform read-only HID++ 2.0 queries against a connected Bluetooth MX Master 4, printing its control count, current DPI, and battery level.

### `knurl haptic [WAVE]`

Play one of the MX Master 4's 15 built-in haptic waveforms (`0..14`, or `sharp`, `click`, `damp`, `bump`, `soft`, `subtle`, `happy`, `angry`, `alert`, `completed`, `done`, `square`, `wave`, `firework`, `mad`, `knock`, `jingle`, `ring`). Defaults to `sharp`.
