---
title: Configuration Schema
description: Complete JSON schema and validation rules for ~/.config/knurl/config.json.
---

Knurl stores all device mappings, mouse hardware preferences, Key Lights, and camera scenes in a single strict JSON file (unknown fields are rejected by `deny_unknown_fields`):

```text
$XDG_CONFIG_HOME/knurl/config.json   (default: ~/.config/knurl/config.json)
```

Validate any edit offline before applying with `knurl check [FILE]`.

## Top-level structure

```json
{
  "au05": { ... },
  "mx4": { ... },
  "lights": { ... },
  "camera": { ... }
}
```

All four sections are optional, though a non-interactive config file must contain at least one section.

## `au05` section

| Field | Type | Description |
| --- | --- | --- |
| `keys` | `Record<string, string>` | Default input-to-action map for the AU05 keypad and dial |
| `apps` | `Record<string, Record<string, string>>` | Per-app overrides keyed by exact case-sensitive app ID |

Mouse hardware fields (`dpi`, `smartshift`, etc.) are rejected under `au05`.

## `mx4` section

| Field | Type | Range / Values |
| --- | --- | --- |
| `keys` | `Record<string, string>` | Input names: `middle`, `back`, `forward`, `gesture`, `shift`, `actions`, `wheelup`, `wheeldown`, `thumbleft`, `thumbright`, `gestureup`, `gesturedown`, `gestureleft`, `gestureright` |
| `apps` | `Record<string, Record<string, string>>` | Per-app overrides keyed by app ID |
| `dpi` | integer | `200` to `8000`, step `50` |
| `smartshift` | integer | `1` to `50` (`50` keeps ratchet engaged) |
| `scroll_force` | integer | `1` to `100` (ratchet notch torque) |
| `wheel_mode` | string | `"ratchet"` or `"free"` |
| `hi_res` | boolean | High-resolution wheel reporting |
| `smooth_scroll` | boolean | Smooth pixel vertical scrolling |
| `scroll_speed` | integer | `1` to `100` |
| `thumb_speed` | integer | `1` to `100` |
| `invert_wheel` | boolean | `true` (Natural) or `false` (Standard) |
| `invert_thumb` | boolean | `true` (Natural) or `false` (Standard) |
| `haptics` | integer | `0` (off) or `1` to `100` |
| `thumb_force` | integer | `1` to `100` |

## `lights` section

Map of up to **8 aliases** (ASCII letters, digits, hyphens; cannot be `all` or `discover` or begin/end with `-`) to light objects:

| Field | Type | Validation |
| --- | --- | --- |
| `host` | string | Required `.local` hostname (e.g., `"panel-a.local"`) |
| `port` | integer | `1` to `65535` (default `9123`) |
| `serial` | string | Required alphanumeric/hyphen hardware serial (must be unique across lights) |

## `camera` section

| Field | Type | Validation / Notes |
| --- | --- | --- |
| `enabled` | boolean | Default `false`. Requires at least one entry in `sources` or `fallback_builtin: true` when `true`. |
| `sources` | `Array<{ id, name }>` | Ordered allowlist, up to 8 unique cameras. `id` starts with `mac:`, `usb:`, or `linux:`. |
| `fps` | integer | Optional: `30` or `60` |
| `fallback_builtin` | boolean | Optional: fall back to the built-in laptop camera |
| `active_scene` | string | Optional: name of active scene from `scenes`, or `""` |
| `active_overlays` | `string[]` | Optional: active overlay keys when no scene overrides them |
| `background` | `BackgroundConfig` | Optional default background |
| `lut` | `LutConfig` | Optional default `.cube` LUT |
| `framing` | `FramingConfig` | Optional default framing |
| `cameras` | `Record<id, CameraSettings>` | Up to 16 per-camera profiles (`builtin` or camera ID) |
| `overlays` | `Record<name, OverlayConfig>` | Up to 32 named image overlays (label cannot be `clear`) |
| `scenes` | `Record<name, SceneConfig>` | Up to 16 named scenes (label cannot be `next` or `none`) |

### Nested camera objects

**`BackgroundConfig`:**
- `mode`: `"none"`, `"blur"`, `"color"`, or `"image"`
- `strength`: number `0` to `40` (for `blur`)
- `color`: `"#RRGGBB"` hex string (for `color`)
- `path`: image file path (for `image`)

**`LutConfig`:**
- `path`: path to `.cube` file
- `intensity`: number `0` to `1`

**`FramingConfig`:**
- `mode`: `"manual"`, `"follow"`, or `"auto"`
- `zoom`: number `1` to `4`
- `follow_zoom`: number `1` to `4`
- `pan_x`, `pan_y`: number `-1` to `1`

**`OverlayConfig`:**
- `path`: image file path (required)
- `x`, `y`: number `-1` to `2`
- `scale`: number `0` to `4`
- `opacity`: number `0` to `1`

**`CameraSettings` (`camera.cameras.<id>`):**
- `mirror`: boolean
- `color`: optional object with `brightness` (`-1..1`), `contrast` (`0..4`), `saturation` (`0..4`), `hue` (`-180..180`), `temperature` (`-4000..4000`), `tint` (`-150..150`), `exposure` (`-4..4`), `sharpness` (`0..2`)
- `uvc`: optional object with `auto_focus` (bool), `focus` (int), `auto_white_balance` (bool), `white_balance` (int), `auto_exposure` (bool), `exposure` (int), `zoom` (int), `brightness` (int), `contrast` (int), `saturation` (int), `sharpness` (int), `hue` (int), `power_line` (int)

**`SceneConfig` (`camera.scenes.<name>`):**
- `camera`: optional camera ID override (or `"builtin"`)
- `overlays`: `string[]` referencing keys in `camera.overlays`
- `background`: optional `BackgroundConfig`
- `lut`: optional `LutConfig`
- `framing`: optional `FramingConfig` (legacy `zoom`, `pan_x`, `pan_y` fields also still decode into manual framing)

## Complete example

```json
{
  "au05": {
    "keys": {
      "voice": "fn",
      "enter": "enter",
      "ctrl+c": "ctrl+c",
      "ctrl+rightbracket": "light:all:toggle",
      "wheelup": "wheelup",
      "wheeldown": "wheeldown"
    },
    "apps": {
      "com.apple.Terminal": {
        "ctrl+rightbracket": "meta+t"
      }
    }
  },
  "mx4": {
    "keys": {
      "back": "mod+leftbracket",
      "forward": "mod+rightbracket",
      "actions": "camera:scene:next",
      "gesture": "mod+tab",
      "gestureleft": "ctrl+left",
      "gestureright": "ctrl+right"
    },
    "dpi": 1600,
    "smartshift": 20,
    "wheel_mode": "ratchet",
    "smooth_scroll": true,
    "haptics": 50
  },
  "lights": {
    "left": { "host": "panel-a.local", "port": 9123, "serial": "EXAMPLE01" }
  },
  "camera": {
    "enabled": true,
    "fps": 60,
    "fallback_builtin": true,
    "sources": [
      { "id": "usb:0fd9:0078:EXAMPLE", "name": "Desk Camera" }
    ],
    "framing": { "mode": "manual", "zoom": 1.0 },
    "scenes": {
      "tight": {
        "framing": { "mode": "follow", "follow_zoom": 1.6 }
      }
    }
  }
}
```
