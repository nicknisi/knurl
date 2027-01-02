---
title: Permissions & Login
description: Grant OS permissions on macOS and Linux, configure per-app lookup on X11 and Wayland, and enable login startup.
---

Knurl does not run as root and never elevates privileges automatically. Configure OS permissions once for your platform.

## macOS permissions

Open **System Settings > Privacy & Security** and grant:

1. **Input Monitoring** (required to capture AU05 and MX Master 4 hardware events).
2. **Accessibility** (required to emit remapped keyboard and mouse events; named **System & App Protection Override** on macOS 27.3).
3. **Local Network** (prompted once when discovering Elgato Key Lights via Bonjour).
4. **Camera** (prompted once when enabling Knurl Camera).

macOS attributes privacy grants to the launching application (for example, `Knurl.app`, Terminal, or a LaunchAgent). Keep permissions scoped to the apps you actually use, and restart Knurl after changing Privacy toggles.

### macOS Camera Extension approval

With the signed `Knurl.app` installed in `/Applications`:

1. Choose **Set Up Camera Extension** from the Knurl menu bar (or run `knurl camera install`).
2. Approve the extension in **System Settings > General > Login Items & Extensions > Camera Extensions** (administrator approval required).
3. Reopen any meeting apps that cached their camera list.

## Linux permissions

Never run Knurl as root or make input device nodes world-writable.

### Input devices (`udev` rules)

- **AU05 Vibe Key** reads `evdev` and requires read access to its `hidraw` node for the K1 voice report.
- **MX Master 4** requires read/write access to its Bluetooth `hidraw` control interface.

On `systemd-logind` desktops, an administrator can grant the active local desktop user device-specific access by creating `/etc/udev/rules.d/70-knurl.rules`:

```txt title="/etc/udev/rules.d/70-knurl.rules"
SUBSYSTEM=="input", KERNEL=="event*", ATTRS{idVendor}=="fff1", ATTRS{idProduct}=="00dd", TAG+="uaccess"
SUBSYSTEM=="hidraw", KERNEL=="hidraw*", ATTRS{idVendor}=="fff1", ATTRS{idProduct}=="00dd", TAG+="uaccess"
SUBSYSTEM=="hidraw", KERNEL=="hidraw*", KERNELS=="0005:046D:B04[28].*", TAG+="uaccess"
```

Reload rules and reconnect your hardware:

```sh
sudo udevadm control --reload-rules
sudo udevadm trigger
```

Verify your device's exact parent attributes with `udevadm info --attribute-walk`.

### Output injection (`/dev/uinput`)

Knurl creates virtual output devices through `/dev/uinput` only after a configured physical device appears. Because write access to `/dev/uinput` allows system-wide input injection, manage it according to your local security policy.

For temporary testing, grant a single-user ACL and revoke it afterward:

```sh
# Grant temporary access to your account
sudo setfacl -m "u:$USER:rw" /dev/uinput

# Revoke when done
sudo setfacl -x "u:$USER" /dev/uinput
```

### Audio, X11, and Wayland app detection

- **Audio (`knurl mic`):** Requires `pactl` with JSON output support (PulseAudio or PipeWire's PulseAudio compatibility layer).
- **X11 per-app profiles:** Install `xdotool`. Knurl uses it to query the foreground process's Linux `comm` name (not required for key output).
- **Wayland per-app profiles:** Base bindings work through `uinput` with no extra tools. For per-app overrides, set `KNURL_APP` to the path of a trusted executable that prints the active app ID to stdout. For example, on Sway:

```sh
#!/bin/sh
swaymsg -t get_tree | jq -r '.. | objects | select(.focused == true) | .app_id // .window_properties.class // empty'
```

When `KNURL_APP` is set, it also overrides X11 `xdotool` lookup.

### Linux local network discovery

Elgato Key Light discovery on Linux requires the Avahi daemon, `avahi-utils` (`avahi-browse`), and `.local` hostname resolution (such as `libnss-mdns`).

## Start at login

Login startup is **off by default**. After validating your default config (`knurl check`), manage your account's startup entry with `knurl login`:

```sh
knurl login on        # start the background manager (and enabled camera) at login
knurl login desktop   # start the menu bar or tray icon and its manager at login
knurl login status    # show current state and startup file path
knurl login off       # remove Knurl's startup entry
```

### Important details

- Startup commands only write or remove your user's autostart file; they do not start, stop, or restart a currently running session.
- Knurl records absolute executable and config paths and refuses to overwrite unmanaged files that lack its ownership marker.
- Rerun `knurl login on` or `knurl login desktop` after upgrading or moving the binary.
- Graphical login sessions often have a narrower `PATH` than interactive shells, so use absolute paths in `exec:` actions.

### Startup file locations

- **macOS:** `~/Library/LaunchAgents/com.github.nicknisi.knurl.plist` (`LimitLoadToSessionType: Aqua`). LaunchAgents may need Input Monitoring and Accessibility approval separately from your terminal.
- **Linux:** `$XDG_CONFIG_HOME/autostart/knurl.desktop` (default `~/.config/autostart/knurl.desktop`). For standalone Wayland compositors that do not process XDG Autostart, launch `knurl run` from your compositor config instead.
