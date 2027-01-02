---
title: Native Editor (knurl-gui)
description: Visual device mapper, MX Master 4 hardware sliders, Key Light controls, and live Knurl Camera Scene Studio in Blood.
---

`knurl-gui` is a standalone native desktop application written in Blood (`ui` and `ui.app`), powered by Metal on macOS and `wgpu-native` (Vulkan) on Linux. The background daemon never loads graphics or UI libraries; close the editor whenever you are finished saving.

## Opening the editor

```sh
knurl-gui                           # edits $XDG_CONFIG_HOME/knurl/config.json
knurl-gui path/to/config.json       # edits a specific JSON file (must be a file, not a directory)
```

On macOS, opening `/Applications/Knurl.app` also opens Settings automatically, and you can reopen it anytime via **Open Settings** or **Camera Sources** in the menu bar.

No running daemon is required to edit or validate a file. Validation runs locally, and `exec:` actions are never executed by the editor.

## Pages and workflows

### AU05 Vibe Key and MX Master 4 mappers

- Click any physical control directly on the device diagram (or its label) to inspect and edit it in the right-hand panel.
- Record keyboard shortcuts interactively, or choose from presets, mouse actions, light actions, camera actions, system actions, or custom executables. **Config value** accepts any valid action string.
- Use the scope tabs above the diagram to switch between **All apps** (defaults) and per-app overrides. Per-app tabs store only differences; inherited defaults display in blue. **Add app** expects the exact app identifier (`knurl app`), not a display name.

### Immediate vs explicit Save

Knurl separates live hardware controls from staged mapping drafts:

- **Saved immediately:** MX Master 4 hardware sliders and options (apply on selection, slider release, arrow key step, or reset), Elgato Key Light power/brightness/temperature controls, and all Knurl Camera source, preview, overlay, scene, and framing changes.
- **Requires Save (`Cmd-S` / `Ctrl-S`):** Key and button binding drafts, per-app overrides, and newly discovered or forgotten Key Light entries. Closing the window discards unsaved binding drafts.

### Scroll direction and optional settings

- **Unchanged** omits a hardware field from JSON so the mouse keeps its own setting (not a factory reset). Use the reset arrow beside a slider to return it to Unchanged.
- **Off** explicitly writes `false`.
- **Scroll direction** sets `invert_wheel` and `invert_thumb` independently (**Natural**, **Standard**, or **Use mouse**).

### Key Lights panel

- Uses the companion `knurl` binary next to `knurl-gui`.
- Click **Find lights** to discover Elgato panels on your LAN and add them to your draft. Click **Save**, then **Refresh** to query live panel status.
- **Forget** stages removing a panel from config on your next **Save**.

### Camera panel

- Drag rows in **Sources** (or focus a row and press **Up** / **Down**) to reorder failover priority. Refreshing never removes temporarily offline cameras.
- On macOS, inspect the live embedded preview, drag overlays directly on the canvas, resize overlay corners, pick resolution/frame rate, and switch framing modes (`manual`, `follow`, `auto`) or scenes.

## Keyboard navigation

| Shortcut | Action |
| --- | --- |
| `Tab` / `Shift-Tab` | Move keyboard focus between controls |
| `Enter` / `Space` | Activate focused button or toggle |
| Arrow keys | Adjust focused slider or reorder focused camera row |
| `Cmd-S` / `Ctrl-S` | Save pending edits |
| `Cmd-Enter` / `Ctrl-Enter` | Validate config without saving |

## File safety and dotfile symlinks

- Writes happen atomically with private file permissions.
- Existing dotfile symlinks are followed and preserved (the editor displays the resolved target path).
- External saves from your text editor reload automatically. If you have unsaved edits in `knurl-gui`, the editor warns you about the conflict instead of silently clobbering either version.
- Invalid JSON, unsupported settings, dangling symlinks, and legacy flat AU05 profiles open read-only so nothing is corrupted.
