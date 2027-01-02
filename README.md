<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="brand/logo-dark.svg">
    <img src="brand/logo-light.svg" alt="Knurl" width="320">
  </picture>
</h1>

A small peripheral manager for macOS and Linux, written in [Blood](https://blood-lang.org/). One background process handles the **Ulanzi AU05 Vibe Key** and **Logitech MX Master 4**. **Elgato Key Lights** work on demand over your local network, without Control Center. The native Blood editor, CLI, and background process share `$XDG_CONFIG_HOME/knurl/config.json` (default `~/.config/knurl/config.json`). No browser, cloud account or always-running light service.

**Hardware status:** AU05 control reports and hold-to-talk were tested on macOS. MX Master 4 support is experimental, tested against HID++ replay fixtures, **not yet on a physical mouse**. Use direct Bluetooth. Bolt, Flow, the graphical Actions Ring and firmware management are not implemented. Knurl can map the Actions Ring button to a shortcut. Primary clicks and cursor motion stay with the OS.

## Quick start

Run `knurl` for a short command guide. `knurl help lights`, `knurl lights --help` and `knurl lights -h` open the same page without contacting your lights. Every public command has help. Output is plain when piped, when `TERM=dumb` or when `NO_COLOR` is set. A typo can produce a suggestion, but Knurl never runs the correction for you.

For a single macOS app, use the [desktop install](#desktop-install) below. For the CLI and standalone editor, use Homebrew. On Homebrew versions that require tap trust, review the [formula](https://github.com/nicknisi/homebrew-tap/blob/main/Formula/knurl.rb) and run `brew trust --formula nicknisi/tap/knurl` first.

```sh
brew install nicknisi/tap/knurl
knurl --version
knurl-gui
```

Alternatively, use `mise use -g github:nicknisi/knurl@latest` or download the [release archive](https://github.com/nicknisi/knurl/releases/latest) for your machine. If mise's minimum release age hides a new release, specify the exact version instead of `latest`. Choose one installer. No Blood toolchain is needed. Installation doesn't create or replace your config, grant device access, start a manager or enable login startup.

| Platform | Archive |
| --- | --- |
| macOS 15+, Apple Silicon | `knurl-darwin-arm64.tar.gz` |
| Linux ARM64 | `knurl-linux-arm64.tar.gz` |
| Linux x86-64 | `knurl-linux-x86_64.tar.gz` |

For direct downloads, get `SHA256SUMS` from the same release. Verify the archive before extracting it, for example `grep '  knurl-darwin-arm64.tar.gz$' SHA256SUMS | shasum -a 256 -c -`. Keep the executables together with the `lib/` directory on Linux. The macOS executables are ad-hoc signed, not notarized.

Linux releases require glibc 2.36+ for the CLI and camera helper, and 2.38+ for the editor. Arch Linux and Ubuntu 24.04 meet both requirements. Debian 12 can run the CLI and camera helper, but not the editor. Ubuntu 22.04 needs a newer runtime than it ships. For a headless machine, `knurl` alone is enough for inputs and lights. The editor includes wgpu-native but still needs a Vulkan driver, Wayland/XCB, xkbcommon, HarfBuzz, Fontconfig and FreeType.

### Desktop install

These packages apply to releases with the corresponding assets, not v0.3.0. Check the [release downloads](https://github.com/nicknisi/knurl/releases/latest) first. Choose **one** installer. Don't run a second manager in a terminal if your menu already started one. Maintainers: see [packaging and release setup](packaging/README.md).

**macOS:** The Homebrew formula includes the menu bar app starting with 0.4.0_1. Run `knurl desktop` to start it or `knurl-gui` for settings alone. No extra install command is needed. The virtual camera extension requires the signed build. When a signed `Knurl.app.zip` is available, install the cask **instead** of the formula with `brew install --cask nicknisi/tap/knurl`. The plain CLI archive doesn't install the app. For a local build run `make app` and open `dist/Knurl (local).app`.

The menu bar shows the running version. After a Homebrew upgrade, save and close Settings, then choose **Restart into Knurl** with the new version number. **Restart Knurl** reloads the current bundle and your saved config without reinstalling anything. **Stop Manager** releases the devices and stops the camera worker without quitting the menu. If you started `knurl run` separately, stop it with Ctrl+C first.

**Arch (x86-64):** Install the verified release with `sudo pacman -U ./knurl-bin-<version>-1-x86_64.pkg.tar.zst`. The `knurl-bin` AUR recipe is also generated on release; AUR publication requires maintainer credentials. Install `libayatana-appindicator` for the optional tray and use `pacman -Qi knurl-bin` for other optional dependencies.

**Ubuntu/Debian:** `sudo apt install ./knurl_<version>_amd64.deb` (use `arm64` on ARM). For a server, pass `--no-install-recommends` to avoid pulling in desktop dependencies. Example config: `/usr/share/knurl/example.json`. Neither package installs a camera driver, changes input permissions or starts a service.

**Linux desktops:** `knurl desktop` starts the optional StatusNotifierItem tray and manager. Use a compatible host such as KDE, Waybar's tray or GNOME with AppIndicator support. The application launcher opens Settings and has a Start Knurl Tray action. Without a tray host use `knurl run` and open `knurl-gui` when needed. No tray or GTK libraries are loaded by the CLI.

**Using the menu:** Open Settings to edit devices. Camera Sources opens the camera tab. Toggle Lights contacts saved lights only when clicked. Start at Login is off by default. Quit stops this menu's manager and video worker. Closing the editor doesn't stop either. To configure inputs interactively for the first time, stop the manager from the menu, run the command below, then press Ctrl+C and start the manager from the menu again.

Check [permissions](#permissions), quit other remappers, then start in a terminal:

```sh
knurl run
```

No config file is required. Connect an AU05 or pair an MX Master 4 over Bluetooth now or later. Knurl asks before taking over each new device type. Type `y` to save and enable it, or decline to skip it for this session. Other configured devices keep working while you decide. On the next run, saved devices reconnect without a prompt.

- **AU05:** hold Voice for Fn. Enter, Ctrl+C, Ctrl+], and the two wheel directions keep their normal actions. This doesn't select a microphone or start recording.
- **MX Master 4:** map Back and Forward to browser navigation (Command+[ and Command+] on macOS, Alt+Left and Alt+Right on Linux). No DPI, SmartShift, wheel or haptic settings are written.
- **Key Lights:** run `knurl lights` separately when you want them. The input manager doesn't scan your network.
- **Virtual camera (experimental):** choose your cameras in priority order in the editor. See [Knurl Camera](#knurl-camera) for one-time system approval.

Knurl adds only the approved section to `$XDG_CONFIG_HOME/knurl/config.json` (default `~/.config/knurl/config.json`). It preserves other sections, including lights, and follows existing dotfile symlinks. Customize in `knurl-gui` or edit the JSON. `run`, `check`, `desktop`, `lights` and `camera` accept `--config FILE` immediately after the command. `run`, `check` and `desktop` also accept a bare file path. Explicit profiles, noninteractive sessions and login startup only manage configured devices. Use `knurl check` to validate a saved profile.

Use `brew upgrade nicknisi/tap/knurl` or `mise upgrade github:nicknisi/knurl` to update. Restart the manager after upgrading. If you opted into [login startup](#start-at-login), rerun `knurl login on` after upgrades because the installed binary path may have changed.

### Build from source

Use [Blood 0.0.28](https://github.com/anomalyco/blood/releases/tag/v0.0.28), Git and Make. On macOS use Apple Silicon, macOS 15+ and Xcode Command Line Tools. On Linux use glibc, Clang 19+, libc and Linux development headers. For the optional Linux editor see [renderer dependencies](gui/README.md#linux-renderer).

```sh
gh repo clone nicknisi/knurl
cd knurl
make daemon                         # no GUI dependencies
./knurl check example.json           # no hardware access
./knurl probe                        # read-only MX Master 4 queries over Bluetooth
```

Check [permissions](#permissions) before running. Stop any previous AU05 manager and quit Options+ or other mouse remappers first. Do not run Knurl as root.

```sh
./knurl run                              # stop with Ctrl+C
```

The optional [starter profile](example.json) includes more shortcuts and per-app examples. The manager and open editor reload saved JSON changes automatically, including atomic replacements. A malformed edit leaves the last valid config active. If you have unsaved edits, the editor warns about the conflict instead of replacing your draft. Disconnecting one device releases its held keys without stopping the other.

**Away from the desk:** Knurl responds to device arrivals and removals, not the number of connected displays. macOS uses IOKit notifications. Linux uses inotify, with a slow fallback scan if notifications are unavailable. The Linux manager creates virtual devices only after an input device appears. Knurl doesn't poll the network at login, on resume or while idle. If you only want lights, skip `knurl run` and login startup.

## Native editor

```sh
make gui
./gui/knurlgui                           # or ./gui/knurlgui path/to/config.json
```

Choose **AU05 Vibe Key** or **MX Master 4**, then click a control on the picture to change what it does. The tabs above the picture switch between all apps and one app. MX Master 4 hardware settings save automatically when you choose an option or release a slider. **Save** writes your other edits, such as button mappings. The editor follows existing symlinks, refuses to replace externally changed files, and never runs mapped scripts. **Key Lights** controls hardware directly, independently of Save. Close the editor when done. The daemon doesn't load the UI or graphics libraries.

`make install` installs `knurl`, `knurl-gui` and the internal camera helper together in `~/.local/bin` without changing your config or login settings. On Linux, `make install-tray` adds the optional tray and desktop entry (build dependency: `libayatana-appindicator3-dev` or Arch's `libayatana-appindicator`). For the daemon alone, install the built `knurl` binary wherever you keep user commands.

## Knurl Camera

Select **Knurl Camera** once in your meeting app. The virtual device stays in place while its separate worker switches physical sources. If the desk camera disappears, Knurl tries the next camera you chose, or sends black frames if none are available. It switches back when the desk camera returns. No audio is routed.

First follow the [macOS Camera Extension or Linux loopback setup](camera/README.md). Open **Camera** in Settings, add only the cameras you want, put the preferred one first, and choose **On**. Camera changes save automatically. On macOS, you can also choose **60 fps** for supported 720p and 1080p sources. The default and 4K rate is 30 fps. Or use:

```sh
knurl camera list                         # names and private IDs, no video
knurl camera use "Desk Camera" "Laptop"   # substitute names or IDs from list
knurl camera on                           # enable in the manager
knurl camera off                          # disable, keep the priority list
knurl camera clear                        # remove all approvals
```

The menu and `knurl run` use `camera.enabled` (default `false`) and `camera.sources` from the same JSON. Saving a list alone doesn't enable video. Once enabled, the worker opens physical inputs only on client demand. No extra camera command is needed. Don't publish camera IDs: they can contain a USB serial number.

## Start at login

After installing and checking your default configuration:

```sh
knurl login on       # manager only, including explicitly enabled camera
knurl login desktop  # instead, launch the menu and its manager
knurl login status
knurl login off      # undo
```

These commands manage only your account's startup entry. Changes take effect on the next graphical login. They do not start, stop or replace a current session. Knurl records the absolute executable and config paths. Run `login on` again if you move either. Use an installed binary, not `blood run`. A desktop login may have a different PATH from your shell, so prefer absolute paths for custom actions.

- macOS: `~/Library/LaunchAgents/com.github.nicknisi.knurl.plist`. A LaunchAgent may need permissions separately from your terminal.
- Linux: `$XDG_CONFIG_HOME/autostart/knurl.desktop` (default `~/.config/autostart`). Requires an XDG Autostart desktop. For a standalone compositor, use its login command to run `knurl run` instead.

## Bindings

Each device has its own `keys` and optional `apps` object. App bindings override individual defaults, not the entire profile. Use `knurl app` or the monitor to find exact, case-sensitive IDs. A held shortcut releases its original keys even when you change focus. An app override changes shortcuts only, not hardware settings.

```json
{
  "au05": {
    "keys": {
      "voice": "fn", "enter": "enter", "ctrl+c": "ctrl+c",
      "ctrl+rightbracket": "mod+r", "wheelup": "wheelup", "wheeldown": "wheeldown"
    },
    "apps": { "com.apple.Terminal": { "ctrl+rightbracket": "meta+t" } }
  },
  "mx4": {
    "keys": {
      "back": "mod+leftbracket", "forward": "mod+rightbracket",
      "actions": "mod+space", "gesture": "mod+tab",
      "gestureleft": "ctrl+left", "gestureright": "ctrl+right"
    },
    "apps": { "firefox": { "back": "alt+left", "forward": "alt+right" } },
    "dpi": 1600, "smartshift": 20, "wheel_mode": "ratchet", "haptics": 50
  }
}
```

- Keyboard: lowercase letters, digits, `f1` through `f20`, arrows, `enter`, `esc`, `backspace`, `tab`, `space`, `home`, `end`, `delete`, `pageup`, `pagedown` and the punctuation names in [mapping.blood](mapping.blood). Physical US key positions, not localized text.
- Chords: `ctrl+shift+p`, `mod+r`, etc. Input modifiers are ordered `ctrl shift alt meta rightctrl rightshift rightalt rightmeta`. On Mac, Alt is Option and Meta is Command. Output-only `mod` means Command on Mac and Ctrl on Linux. `fn` is a standalone output, not a chord prefix.
- Mouse actions: `middleclick`, `backclick`, `forwardclick`, `wheelup`, `wheeldown`, `scrollleft`, `scrollright`. Wheel movements are taps, not held keys.
- Light actions: `light:all:toggle`, `light:left:on`, `light:right:brightness:60` or `light:all:temperature:4500`. Use the aliases in your `lights` section. Bind them to buttons, not fast wheel ticks. Requests run separately so a missing light cannot delay key releases. Another light request from the same process is ignored while one is in flight.
- Other actions: `none` suppresses an input. `mic` selects the AU05 as the system default input. `missioncontrol` opens Mission Control on macOS. `exec:program` runs a trusted executable by path or PATH name. No shell, arguments or tilde expansion. Use a quick script: the event loop waits for it with a two-second timeout. **Only load configs you trust.**

### AU05 Vibe Key

Use the USB receiver (`fff1:00dd`) and wake the keypad. `knurl monitor au05` captures the keypad exclusively and prints your inputs without performing actions. Use Ctrl+C on another keyboard to exit. Unbound keypad inputs are suppressed while running. For a chord, use the full name from the last down line. A standalone modifier mapping also fires if it starts a longer chord.

| Control | Observed input |
| --- | --- |
| Voice / K1 | `voice` |
| Confirm / K2 | `enter` |
| Cancel / K3 | `ctrl+c` |
| Knob press | `ctrl+rightbracket` |
| Clockwise / counterclockwise | `wheeldown` / `wheelup` |

Inputs depend on the last offline preset. Knurl recognizes the special K1 report even though macOS discards it as a regular key. It doesn't program the device, lights or Bluetooth firmware. Old AU05-only JSON with top-level `keys` and `apps` still works in the CLI; wrap it in `{"au05": ...}` for the editor.

The microphone is a standard USB audio input. Run `knurl mic` to change the system default until you change it back. Knurl never records or transcribes. For **Hex**, select **AU05** inside Hex and choose **Fn**, **Hold**. App preferences can override the system default. On Linux, `fn` emits `KEY_FN`; if unsupported, bind another shortcut.

### MX Master 4

Knurl uses HID++ 2.0 directly over Bluetooth (`046d:b042`, also matches `046d:b048`). It resolves feature indexes from the device rather than assuming a firmware layout.

| Input | Control |
| --- | --- |
| `middle`, `back`, `forward` | Wheel click and side buttons |
| `shift` | Wheel mode button (not keyboard Shift) |
| `actions` | Haptic thumb / Actions Ring button |
| `gesture` | Gesture button |
| `gestureup`, `gesturedown`, `gestureleft`, `gestureright` | Hold gesture, move, release |
| `wheelup`, `wheeldown` | Main wheel |
| `thumbleft`, `thumbright` | Thumb wheel |

Only configured buttons and wheel axes are diverted. An app-only binding also requires diversion. Outside the app, middle/back/forward and wheel actions fall back to synthesized clicks or scrolling. For special buttons, set a default action if you want one. With directional gestures configured, `gesture` fires as a tap on release without a swipe. Use a standalone binding for hold behavior.

Hardware fields are optional under `mx4`. Omit a field to leave it alone. Explicit changes can remain on the device after Knurl exits. Removing a setting isn't a factory reset.

| Field | Values |
| --- | --- |
| `dpi` | 200 to 8000, increments of 50 |
| `smartshift` | 1 to 50 (50 keeps ratchet engaged) |
| `scroll_force` | 1 to 100 (ratchet notch torque) |
| `wheel_mode` | `"free"` or `"ratchet"` |
| `smooth_scroll` | true or false (diverts hi-res wheel to smooth pixel scroll) |
| `scroll_speed`, `thumb_speed` | 1 to 100 (smooth vertical / horizontal thumb-wheel speed) |
| `hi_res`, `invert_wheel`, `invert_thumb` | true or false |
| `haptics` | 0 disables, 1 to 100 sets intensity |
| `thumb_force` | 1 to 100 (Actions Ring press-force threshold) |

In **MX Master 4 > Scroll direction**, **Natural** (the macOS default) moves content up when you roll the main wheel away from you and left when you roll the thumb wheel up. **Standard** moves content down and right instead. **Use mouse** omits that wheel's inversion setting.

For smooth scrolling on macOS, Knurl applies `invert_wheel` and `invert_thumb` in software (`true` for Natural, `false` for Standard) and restores the mouse's previous inversion bits when it releases the wheels. For native scrolling, the flags control hardware inversion and macOS also applies its scrolling preference.

Set `thumb_speed` to enable smooth horizontal scrolling and macOS swipe gestures, such as showing and hiding the Rex sidebar. Leave the two thumb directions unbound or set them to `scrollleft` and `scrollright`. Custom thumb bindings, including app overrides, use individual wheel steps instead.

**First live test:** Quit Options+ and stop Knurl if running. Switch the mouse to this computer. Start with `knurl probe` for the reported control count, DPI and battery. Then `knurl monitor mx4` temporarily diverts programmable controls and both wheels without sending output. Press buttons and turn the wheels. Exit with Ctrl+C, then test `knurl run` in a scratch document. Knurl releases temporary diversions on clean exit. If interrupted by a crash, power-cycle the mouse. Verify your workflow before uninstalling Options+.

### Elgato Key Lights

Connect provisioned Key Lights to the same local network as your computer. **Run `knurl lights` or go straight to `knurl lights toggle`.** When no lights are saved, Knurl shows the lights it found and asks once. Confirm to save them privately alongside existing bindings. For a first command that changes a light, type `y` to save and perform the command. Declining leaves both the config and the lights unchanged.

Omit the name to target all saved lights. Once configured, Knurl never substitutes newly discovered lights for offline ones. To add more, use **Key Lights > Find lights** in the editor, then **Save**. Discovery merges by serial, keeping aliases and lights that are temporarily absent. **Refresh** reads current settings. Power and level controls act immediately; **Forget** removes the light from the configuration when you save.

```sh
knurl lights                             # status and first-run setup
knurl lights toggle                      # all on if any reachable light is off
knurl lights on
knurl lights brightness 60               # 1 to 100 percent
knurl lights temperature 4500             # 2900 to 7000 Kelvin
knurl lights left on
knurl lights right brightness 60
knurl lights all off                     # same as knurl lights off
knurl lights --help
knurl lights discover                    # private JSON map, no writes
knurl lights --config /path/to/config.json left status
```

Terminal output shows power, brightness and Kelvin. Redirected output stays JSON. Scripts never prompt, save new devices or control unconfirmed lights. Run `knurl lights` once in a terminal before scripting changes. `discover` always prints JSON without saving. For manual setup, put its output under the top-level `lights` key. Example with fictitious values:

```json
{
  "lights": {
    "left":  {"host": "panel-a.local", "port": 9123, "serial": "EXAMPLE01"},
    "right": {"host": "panel-b.local", "port": 9123, "serial": "EXAMPLE02"}
  }
}
```

Use up to eight aliases (letters, digits and hyphens, excluding `all` and `discover`). Hostnames follow DHCP changes. The host and serial are device identifiers: exclude them from public dotfiles. If a light's hostname changes, run discovery again. Changing brightness or temperature sends only that property. The hardware reports reciprocal color temperature, so the Kelvin readout is approximate.

The CLI uses `curl` with direct, bounded HTTP requests and checks the product and serial before control. This avoids accidental changes to a different device; it isn't authentication. Use a trusted LAN. One unavailable light doesn't block the others from receiving the command. Inspect `status` for each light; an incomplete operation exits nonzero. macOS discovery uses Bonjour (`_elg._tcp`); allow Local Network access if asked. Linux discovery uses `avahi-browse` (Avahi daemon and `avahi-utils`) and requires `.local` name resolution, e.g. `libnss-mdns`. Initial Wi-Fi provisioning, firmware updates and changing network settings aren't included.

## Permissions

**macOS:** In System Settings > Privacy & Security, allow Input Monitoring for capture and Accessibility for output (called System & App Protection Override on macOS 27.3). macOS may attribute access to the launching app. Limit permissions to the apps you need where possible. Restart after changing permissions. Profiles use bundle identifiers.

**Linux:** AU05 capture uses evdev. The special K1 report needs read access to the receiver's hidraw node. MX Master 4 needs read/write access to its Bluetooth hidraw control interface. Output uses `/dev/uinput`. Never grant world access to input devices or run the daemon as root.

On systemd-logind desktops an administrator can grant the active local user device-specific access with `/etc/udev/rules.d/70-knurl.rules`. Reload udev rules and reconnect afterward. Verify the parent attributes on your machine using `udevadm info --attribute-walk`.

```udev
SUBSYSTEM=="input", KERNEL=="event*", ATTRS{idVendor}=="fff1", ATTRS{idProduct}=="00dd", TAG+="uaccess"
SUBSYSTEM=="hidraw", KERNEL=="hidraw*", ATTRS{idVendor}=="fff1", ATTRS{idProduct}=="00dd", TAG+="uaccess"
SUBSYSTEM=="hidraw", KERNEL=="hidraw*", KERNELS=="0005:046D:B04[28].*", TAG+="uaccess"
```

Handle `/dev/uinput` separately under local permissions policy. Anyone with write access can inject input system-wide. For temporary testing an administrator can grant a user-specific ACL with `sudo setfacl -m "u:$USER:rw" /dev/uinput` and remove that grant with `sudo setfacl -x "u:$USER" /dev/uinput`.

- Audio: `pactl` with JSON support (PulseAudio or PipeWire's PulseAudio compatibility server).
- X11 profiles: install `xdotool` to look up the foreground process's Linux `comm` name. It isn't needed for output.
- Wayland: base bindings work via uinput. For profiles set `KNURL_APP` to a trusted executable that prints the foreground app ID. A Sway helper can run `swaymsg -t get_tree | jq -r '.. | objects | select(.focused == true) | .app_id // .window_properties.class // empty'`. Without a helper Wayland uses base bindings. A helper also overrides X11 lookup.

## Development

`make test` requires Python 3 for the terminal tests. It builds both binaries and runs Blood checks, lint, native event tests, isolated login and light setup tests, and a simulated HID++ session covering feature discovery, button holds, gestures, high-resolution scrolling, device loss, reconnection and restore. No physical input or startup settings are changed by the tests.

### Releases

Use Conventional Commits on `main`: `fix:` for a patch, `feat:` for a minor, and `!` or a `BREAKING CHANGE:` footer for a breaking change. Before 1.0, breaking changes bump the minor version. Release Please maintains one release PR for both binaries, the changelog, `version.txt` and the release manifest. Review and merge it to release. No manual version bump or tag is required.

CI runs the build, tests and archive checks on all three targets. Only a push to `main` or a manual run on `main` can run Release Please. Enable **Settings > Actions > General > Allow GitHub Actions to create and approve pull requests** for the built-in token. The workflow doesn't auto-approve or merge PRs. The release stays a draft until the tested SHA matches the release commit and all archives and `SHA256SUMS` have uploaded. If publication is interrupted, check the draft target against that run's SHA and restore any missing assets from that run before publishing. The [Homebrew tap](https://github.com/nicknisi/homebrew-tap) checks published releases separately.

[main.blood](main.blood) dispatches events to [shared mapping logic](mapping.blood). The MX protocol and settings are in [mouse.blood](mouse.blood); [native/](native/) handles platform I/O. To add a device, give it a JSON section and GUI descriptor, match its specific interfaces, translate reports to a separate input ID range, and test release-on-disconnect. New device support requires code, not a downloaded plugin.

Protocol references: [Solaar's MX Master 4 device report](https://github.com/pwr-Solaar/Solaar/issues/3030), [Solaar settings](https://github.com/pwr-Solaar/Solaar/blob/master/lib/logitech_receiver/settings_templates.py), [MX4 HID++ feature documentation](https://github.com/1905/rs-mx4-mouse/blob/HEAD/crates/mx4-core/src/hidpp.rs), [Ulanzi's AU05 guide](https://docs.ulanzistudio.com/vibekey/en/au05/).
