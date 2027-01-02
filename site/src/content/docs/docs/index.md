---
title: Overview
description: What Knurl manages, how its components fit together, and what hardware is supported.
---

Knurl is a native peripheral manager for macOS and Linux, written in [Blood](https://blood-lang.org/). One lightweight background process handles your **Ulanzi AU05 Vibe Key**, **Logitech MX Master 4**, and **Knurl Camera**, while **Elgato Key Lights** are controlled on demand over your local network without Control Center.

The CLI (`knurl`), native editor (`knurl-gui`), menu bar / tray app (`knurl desktop`), and virtual camera worker all share one file:

```text
$XDG_CONFIG_HOME/knurl/config.json   (default: ~/.config/knurl/config.json)
```

No browser runtime, cloud account, telemetry, or always-running light service is involved.

## What Knurl replaces

| Peripheral | Vendor requirement | Knurl behavior |
| --- | --- | --- |
| **Ulanzi AU05 Vibe Key** | macOS ignores the K1 voice report; Linux requires custom evdev/hidraw scripts | Direct USB HID (`fff1:00dd`) capture for hold-to-talk `fn`, dial, chords, per-app overrides, and system mic switching |
| **Logitech MX Master 4** | Logi Options+ daemon and account (no official Linux app) | Direct Bluetooth HID++ 2.0 (`046d:b042` / `046d:b048`) with DPI, SmartShift, ratchet torque, smooth elastic scrolling, gestures, and haptics |
| **Elgato Key Lights** | Always-running Control Center daemon | On-demand local HTTP discovery via Bonjour or Avahi, serial verification, CLI, GUI sliders, and button bindings |
| **Virtual Camera** | Re-selecting cameras in meeting apps after docking or undocking | Core Media I/O extension (macOS) or `v4l2loopback` (Linux) with source failover, 60 fps, overlays, LUTs, UVC controls, and face tracking |

## Hardware support status

- **Ulanzi AU05 Vibe Key:** Control reports and hold-to-talk have been tested on macOS. Uses the USB receiver (`fff1:00dd`). Does not flash firmware or LED modes.
- **Logitech MX Master 4:** Direct Bluetooth HID++ 2.0. Primary left/right clicks and cursor motion stay with the OS. Bolt receivers, Flow, Logitech's graphical Actions Ring overlay, and firmware updates are not implemented (the Actions Ring button itself can be mapped to any Knurl action).
- **Elgato Key Lights:** Local LAN control over `_elg._tcp`. Initial Wi-Fi provisioning and firmware updates are out of scope.
- **Knurl Camera:** Supported on macOS 15+ (Apple Silicon, requires the signed `Knurl.app` in `/Applications`) and Linux (`v4l2loopback` 0.13.2+ with YUYV USB cameras that expose a serial number).

## Design principles

1. **One config file, live reloaded.** Saving edits from `knurl-gui` or your text editor reloads the running daemon and camera worker atomically. Dotfile symlinks are followed and preserved.
2. **Explicit opt-in.** Installing Knurl never writes a config, grants input permissions, starts a background daemon, or registers a login item. Running `knurl run` interactively prompts before taking over each newly detected device.
3. **Zero idle network polling.** Knurl responds to OS device notifications (IOKit on macOS, inotify on Linux) and only talks to Key Lights when you run a command or press a bound button.
4. **Verified downloads.** Every release archive, package, and macOS bundle is checksummed in `SHA256SUMS`. Signed macOS releases are notarized by Apple and support verified in-app updates.

## Where to go next

- [Install Knurl](/docs/installation/) via DMG, hosted `install.sh`, Homebrew, `.deb`, Arch package, or `mise`.
- Follow the [Quick Start](/docs/quick-start/) to run your first interactive setup.
- Set up [Permissions & Login](/docs/permissions-and-login/) for macOS Privacy settings or Linux `udev` rules.
- Explore device guides for [AU05 Vibe Key](/docs/devices/au05/), [MX Master 4](/docs/devices/mx-master-4/), [Elgato Key Lights](/docs/devices/key-lights/), and [Knurl Camera](/docs/camera/).
