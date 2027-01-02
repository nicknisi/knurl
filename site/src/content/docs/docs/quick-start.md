---
title: Quick Start
description: Verify your installation, run first-time interactive setup, and open the native editor.
---

Once Knurl is installed, verify the binary and browse built-in help:

```sh
knurl --version
knurl                 # short command guide
knurl help lights     # same as: knurl lights --help
```

Every public subcommand supports `--help` and `-h` without contacting hardware or your network. Output stays plain when piped, when `TERM=dumb`, or when `NO_COLOR` is set.

## 1. Check permissions and stop competing remappers

Before starting the manager:

- Quit Logi Options+, Karabiner remappings for the AU05, or any other daemon currently capturing your mouse or keypad.
- On macOS, grant **Input Monitoring** and **Accessibility** permissions (see [Permissions & Login](/docs/permissions-and-login/)).
- On Linux, apply the `udev` rules for `fff1:00dd` / `046d:b042` and ensure `/dev/uinput` access without running Knurl as root.

## 2. Run first-time interactive setup

No configuration file is required to begin:

```sh
knurl run
```

Connect your AU05 USB receiver or pair your MX Master 4 over Bluetooth now or later. When Knurl detects a new unconfigured device type, it asks before taking over:

- Type `y` to save default bindings to `~/.config/knurl/config.json` and enable that device.
- Decline to skip it for the current session.

Other already-configured devices continue working while you decide. On subsequent runs, saved devices reconnect automatically without prompting.

### Default starter profiles

When you approve a device during interactive setup, Knurl writes a conservative baseline:

- **AU05 Vibe Key:** Hold **Voice** for `fn`. `enter`, `ctrl+c`, `ctrl+]`, and the two dial directions keep normal actions. Does not switch your microphone or start audio recording.
- **MX Master 4:** Maps **Back** and **Forward** to browser navigation (`mod+leftbracket` and `mod+rightbracket`). Leaves DPI, SmartShift, wheel mode, and haptics untouched until you configure them.

Knurl adds only the approved section to `~/.config/knurl/config.json`, preserves existing sections (including `lights` and `camera`), and follows dotfile symlinks.

## 3. Customize visually with `knurl-gui`

Open the native Blood settings editor at any time:

```sh
knurl-gui
```

Or open **Settings** from the menu bar / tray app (`Knurl.app` or `knurl desktop`):

- Click any button or wheel on the **AU05 Vibe Key** or **MX Master 4** diagram to record a shortcut or pick a mouse, light, camera, or system action.
- Switch tabs above the diagram between **All apps** and individual app overrides.
- Adjust MX Master 4 hardware sliders (saved immediately on release).
- Click **Save** (`Cmd-S` / `Ctrl-S`) to write button bindings and light lists. The running manager reloads automatically.

## 4. Try Elgato Key Lights (no daemon needed)

If you have provisioned Elgato Key Lights on your local network:

```sh
knurl lights          # discovers panels and asks once before saving
knurl lights toggle   # switches all saved lights together
```

The input manager (`knurl run`) never scans your network. If you only want Key Light control, you do not need `knurl run` or login startup at all.

## 5. Run from the menu bar or tray

Stop any foreground `knurl run` with `Ctrl+C`, then launch the desktop wrapper:

- **macOS:** Open `/Applications/Knurl.app` (or run `knurl desktop`).
- **Linux:** Run `knurl desktop` on a desktop with StatusNotifierItem / AppIndicator support (KDE, Waybar, GNOME with AppIndicator).

Do not run `knurl run` in a terminal while the menu bar or tray manager is already running. Use **Stop Manager** in the menu if you want to run `knurl monitor` or `knurl probe` interactively, then start it again when done.

## 6. Validate changes offline

Check any JSON config file before deploying or syncing dotfiles:

```sh
knurl check
knurl check ./desk.json
```

Exit code `0` means valid syntax, valid key names, valid hardware ranges, and matching light/camera action targets.
