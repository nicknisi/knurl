# au05

A small, foreground manager for the **Ulanzi AU05 Vibe Key USB receiver** (USB `fff1:00dd`). No Ulanzi Studio, background web server, or cloud account. Blood handles configuration, app profiles and key state. Small Objective-C and C adapters connect to the OS.

The receiver is already a USB microphone. `au05 mic` changes the system default input; it doesn't record or transcribe anything. Apps with their own audio settings may still need you to select **AU05**. For dictation, set your existing speech app's hold-to-talk shortcut to match an output below.

This remaps the keyboard and wheel events from the device's last offline preset. It does not program firmware, lights, noise reduction or Bluetooth. [Ulanzi's guide](https://docs.ulanzistudio.com/vibekey/en/au05/) says macOS Fn is unavailable offline. On the tested AU05, the mic key still sent a distinctive USB keyboard report. The manager recognizes it as the input-only name `voice`, not as a system Fn key.

## Try it

Connect the USB receiver, wake the keypad and close other remappers. Use the executable built for your machine. Run from this directory:

```sh
./au05 monitor
```

Press K1 (voice), K2 (confirm), K3 (cancel), then press and turn the knob. **Monitor captures the AU05 exclusively** and prints inputs and app IDs without running actions. It doesn't capture your normal keyboard. Use Ctrl+C on that keyboard to stop. For a chord, use the complete name on the last down line (for example, `meta+h`, not just `meta`). Check for a matching up event before using hold-to-talk.

```sh
./au05 check example.json    # validates without touching hardware
./au05 mic                   # optional, changes the default input until you change it back
./au05 run example.json      # Ctrl+C to stop
```

Test in a scratch document first. On the tested receiver these were the inputs and the starter actions:

| Control | JSON input | Starter action |
| --- | --- | --- |
| Mic / K1 | `voice` | Hold Fn |
| ✓ / K2 | `enter` | Enter |
| × / K3 | `ctrl+c` | Ctrl+C |
| Knob press | `ctrl+rightbracket` | Ctrl+] |
| Clockwise | `wheeldown` | Scroll down |
| Counterclockwise | `wheelup` | Scroll up |

For Hex on macOS, set the dictation shortcut to **Fn**, mode to **Hold**, and microphone to **AU05** in Hex. The `fn` action sends a modifier press and release; it does not select the audio input. Hex's microphone preference overrides the system default. On Linux, `fn` emits `KEY_FN`; if your desktop doesn't support it, choose a regular shortcut instead.

Presses hold the chosen shortcut until release, even when focus changes. Each wheel step is handled separately. Unbound inputs are suppressed. Exit to restore normal offline behavior. Restart after disconnecting or editing the file.

## Dotfiles

```sh
dir="${XDG_CONFIG_HOME:-$HOME/.config}/au05"
mkdir -p "$dir"
cp -n example.json "$dir/config.json"   # or symlink your dotfile here
./au05 check
./au05 run
```

Edit JSON directly or open [editor.html](editor.html) locally. It starts with the example, not your installed config. Use **Open JSON** to load your file. Download, review and place the new file in your dotfiles, then run `au05 check` before restarting. The editor does not run actions or contact the manager.

```json
{
  "keys": {
    "voice": "fn",
    "enter": "enter",
    "ctrl+c": "esc",
    "ctrl+rightbracket": "mod+r",
    "wheelup": "wheelup",
    "wheeldown": "wheeldown"
  },
  "apps": {
    "com.apple.Terminal": { "enter": "ctrl+c" },
    "firefox": { "enter": "mod+l" }
  }
}
```

Inputs depend on your preset. The starter also handles `meta+h` and `rightalt` for voice, `esc` for cancel and `backspace` for knob press (reload, or a new tab in the example profiles). Confirm yours with `monitor`. A standalone modifier mapping fires immediately, even if it starts a longer chord.

- Use lowercase letters, digits, `f1` to `f20`, arrows (`left`, `right`, `up`, `down`), `enter`, `esc`, `backspace`, `tab`, `space`, `home`, `end`, `delete`, `pageup`, `pagedown`, or the punctuation names in [mapping.blood](mapping.blood). Names refer to US **physical positions**, not localized characters.
- Combine modifiers in input order: `ctrl`, `shift`, `alt`, `meta`, `rightctrl`, `rightshift`, `rightalt`, `rightmeta`, then the key. Example: `ctrl+shift+p`. On Mac, alt is Option and meta is Command. Output-only `mod` is Command on Mac, Ctrl on Linux.
- `wheelup` and `wheeldown` can be inputs or outputs on their own. Other actions: `mic` selects the AU05, `none` suppresses an input, `exec:my-script` runs a single trusted executable by path or PATH name. No shell, arguments or tilde expansion. Use a quick script: the event loop waits for it, with a two-second timeout. **Never run as root or load untrusted configs.**
- `apps` is optional. Its keys are case-sensitive. Run `au05 app` for the current ID or switch windows during `au05 monitor`. Missing overrides fall back to `keys`. Without profiles, `run` doesn't query the foreground app.

## Platforms and permissions

**macOS** (Apple Silicon, macOS 15+): under System Settings > Privacy & Security, Input Monitoring is required for capture. Shortcut output also needs Accessibility (called **System & App Protection Override** on macOS 27.3). When run from a terminal, macOS may attribute access to its host, such as Rex Server.app. That permission extends beyond this utility. Limit access to the apps you need if offered **Choose Apps**. Restart after granting access. App IDs are bundle identifiers. CoreAudio selects an input whose name contains AU05.

**Linux** (glibc): the logged-in user needs read access to the receiver's evdev nodes for capture and write access to `/dev/uinput` for output. Load the `uinput` kernel module if needed. Do not grant world access or add yourself to the entire input group just for this. On a systemd-logind desktop, an administrator can grant access to the receiver with a rule such as `/etc/udev/rules.d/70-au05.rules`, reload udev rules and reconnect:

```udev
SUBSYSTEM=="input", KERNEL=="event*", ATTRS{idVendor}=="fff1", ATTRS{idProduct}=="00dd", TAG+="uaccess"
SUBSYSTEM=="hidraw", KERNEL=="hidraw*", ATTRS{idVendor}=="fff1", ATTRS{idProduct}=="00dd", TAG+="uaccess"
```

The `hidraw` rule is only needed for the special `voice` report, which evdev filters out. The manager opens the matching receiver's input-side hidraw node read-only. Without access it warns and keeps regular shortcuts and scrolling available.

Handle `/dev/uinput` separately under your local permissions policy. Anyone with write access can inject input system-wide. For a temporary test, an administrator can grant a user-specific ACL, e.g. `sudo setfacl -m "u:$USER:rw" /dev/uinput` and remove that test grant with `sudo setfacl -x "u:$USER" /dev/uinput`.

- Audio: `pactl` with JSON support (PulseAudio or PipeWire's PulseAudio compatibility server). Both platforms refuse to switch when the AU05 match is missing or ambiguous.
- X11 profiles: install `xdotool`; app IDs come from the focused process's Linux `comm` name. No xdotool is needed to send keys.
- Wayland: base bindings work via uinput. For profiles, point `AU05_APP` at a trusted executable that prints the active app ID. For example, a Sway helper could run `swaymsg -t get_tree | jq -r '.. | objects | select(.focused == true) | .app_id // .window_properties.class // empty'`. Without a helper, Wayland uses base bindings. A helper also overrides X11 detection.

## Build

Use [Blood 0.0.28](https://github.com/anomalyco/blood/releases/tag/v0.0.28) and Xcode Command Line Tools on macOS or Clang 16+ with libc and Linux headers on Linux. The compiler is pre-alpha; the version is pinned. No third-party Blood packages.

```sh
blood check
blood test --release
cc tests/voice.c -o /tmp/au05-voice-test && /tmp/au05-voice-test
# macOS only: inspect the Fn events without posting them
clang tests/fn.m -framework AppKit -framework CoreAudio -framework IOKit -framework CoreGraphics -o /tmp/au05-fn-test && /tmp/au05-fn-test
blood lint
blood build --release --opt z
```

This creates `./au05`. Build on the destination platform. Only the executable and your config are needed at runtime, plus the Linux utilities for the features you use.
