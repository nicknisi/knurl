---
title: MX Master 4
description: Direct Bluetooth HID++ 2.0 remapping, smooth elastic scrolling, DPI, SmartShift, gestures, and haptics for the Logitech MX Master 4.
---

Knurl talks **HID++ 2.0** directly to the **Logitech MX Master 4** over Bluetooth (`046d:b042`, also matching `046d:b048`). Feature indexes are resolved dynamically from the mouse rather than hardcoded to a single firmware layout.

Primary left/right clicks and pointer movement always stay with your operating system. Bolt receivers, Flow, Logitech's graphical Actions Ring UI, and firmware updates are not implemented, though you can bind the Actions Ring button (`actions`) to any Knurl shortcut, light command, camera scene, or executable.

## First live check

1. Quit Logi Options+ and stop any running Knurl instance.
2. Switch the MX Master 4 to your computer over direct Bluetooth.
3. Run a read-only hardware query:

```sh
knurl probe
```

`knurl probe` prints the reported control count, current DPI, and battery level without changing any mouse settings.

4. Inspect live button and wheel events without emitting actions:

```sh
knurl monitor mx4
```

Press `Ctrl+C` to release temporary diversions, then test `knurl run` in a scratch document. Knurl restores temporary diversions on clean exit. If interrupted by a crash, power-cycle the mouse.

## Programmable inputs

| Input name | Physical control |
| --- | --- |
| `middle` | Main scroll wheel click |
| `back`, `forward` | Side navigation buttons |
| `shift` | Wheel mode button behind the main wheel (not keyboard Shift) |
| `actions` | Haptic thumb / Actions Ring button |
| `gesture` | Gesture button (tap when directional gestures are bound, hold otherwise) |
| `gestureup`, `gesturedown`, `gestureleft`, `gestureright` | Hold gesture button, move mouse, release |
| `wheelup`, `wheeldown` | Main scroll wheel |
| `thumbleft`, `thumbright` | Horizontal thumb wheel |

Only buttons and wheel axes referenced in `keys` or `apps` are diverted. When an input is bound only in an app override, Knurl synthesizes the normal default action (`middleclick`, `backclick`, `forwardclick`, or normal scroll) in all other apps. For special buttons (`shift`, `actions`, `gesture`), define a default in `keys` if you want them active globally.

## Hardware settings

All hardware fields under `mx4` are optional. Omit a field to leave the mouse's current setting untouched. Explicit hardware settings can persist on the mouse after Knurl exits; removing a field from JSON does not perform a factory reset.

| Field | Type & range | Behavior |
| --- | --- | --- |
| `dpi` | integer, `200` to `8000` (step `50`) | Pointer sensitivity |
| `smartshift` | integer, `1` to `50` | Free-spin threshold (`50` keeps ratchet engaged) |
| `scroll_force` | integer, `1` to `100` | Ratchet notch torque |
| `wheel_mode` | `"ratchet"` or `"free"` | Main wheel mode |
| `hi_res` | boolean | High-resolution wheel reporting |
| `smooth_scroll` | boolean | Diverts hi-res main wheel for smooth pixel scrolling (with macOS elastic scroll phases and momentum physics) |
| `scroll_speed` | integer, `1` to `100` | Smooth vertical wheel speed |
| `thumb_speed` | integer, `1` to `100` | Smooth horizontal thumb-wheel speed and macOS swipe gestures |
| `invert_wheel` | boolean | Main wheel direction (`true` = Natural, `false` = Standard) |
| `invert_thumb` | boolean | Thumb wheel direction (`true` = Natural, `false` = Standard) |
| `haptics` | integer, `0` to `100` | `0` disables haptics; `1` to `100` sets intensity |
| `thumb_force` | integer, `1` to `100` | Actions Ring press-force activation threshold |

In `knurl-gui`, changing any MX Master 4 hardware setting applies and saves immediately when you choose an option or release a slider, independent of clicking **Save** for button drafts.

### Scroll direction and smooth scrolling

- **Natural** (the macOS default) moves content up when rolling the main wheel away from you, and left when rolling the thumb wheel up. **Standard** reverses that direction. **Use mouse** in the editor omits the field.
- When `smooth_scroll` is enabled on macOS, Knurl applies `invert_wheel` and `invert_thumb` in software and restores the mouse's original hardware inversion bits on release. For native scrolling, the flags program hardware inversion alongside macOS's own scrolling setting.
- Set `thumb_speed` (with `thumbleft` / `thumbright` unbound or mapped to `scrollleft` / `scrollright`) to enable smooth horizontal scrolling and macOS swipe gestures (such as toggling sidebars). Custom thumb bindings or per-app thumb overrides use discrete wheel steps instead.

## Haptic waveforms

Trigger any of the MX Master 4's 15 built-in haptic waveforms from the CLI:

```sh
knurl haptic             # defaults to sharp (0)
knurl haptic knock
knurl haptic 7           # completed
```

Supported waveform names and IDs:

| ID | Names | ID | Names | ID | Names |
| --- | --- | --- | --- | --- | --- |
| `0` | `sharp`, `click` | `5` | `happy` | `10` | `firework` |
| `1` | `damp` | `6` | `angry`, `alert` | `11` | `mad` |
| `2` | `bump` | `7` | `completed`, `done` | `12` | `knock` |
| `3` | `soft` | `8` | `square` | `13` | `jingle` |
| `4` | `subtle` | `9` | `wave` | `14` | `ring` |

## Example configuration

```json
{
  "mx4": {
    "keys": {
      "back": "mod+leftbracket",
      "forward": "mod+rightbracket",
      "actions": "mod+space",
      "gesture": "mod+tab",
      "gestureleft": "ctrl+left",
      "gestureright": "ctrl+right"
    },
    "apps": {
      "firefox": {
        "back": "alt+left",
        "forward": "alt+right"
      }
    },
    "dpi": 1600,
    "smartshift": 20,
    "wheel_mode": "ratchet",
    "smooth_scroll": true,
    "scroll_speed": 50,
    "thumb_speed": 50,
    "haptics": 50
  }
}
```
