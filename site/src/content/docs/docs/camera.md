---
title: Knurl Camera & Scene Studio
description: Virtual camera failover, 720p/1080p/4K up to 60 fps, embedded live preview, draggable overlays, backgrounds, LUTs, UVC controls, and face tracking.
---

Select **Knurl Camera** once in Zoom, Meet, OBS, or any call app. Knurl's separate camera worker bridges your approved physical cameras in priority order, switching cleanly when you dock, undock, or unplug a webcam, and sending black frames (never a frozen or recorded frame) if no approved source is available.

No microphone audio is captured or routed by Knurl Camera. Physical cameras are only opened when a client app is actively consuming video.

## Platform setup

### macOS 15+ (Apple Silicon)

Knurl Camera on macOS uses a **Core Media I/O Camera Extension** embedded inside the signed **Knurl.app**. Ad-hoc CLI builds and the Homebrew formula do not carry the Apple entitlements required for system extensions.

1. Install the signed `Knurl.app` in `/Applications` (via `Knurl.dmg`, `/install.sh`, or `brew install --cask nicknisi/tap/knurl`).
2. Launch `/Applications/Knurl.app` and click **Set Up Camera Extension** in the menu bar (or run `knurl camera install`).
3. Approve the extension in **System Settings > General > Login Items & Extensions > Camera Extensions** (requires administrator authentication).
4. Add your cameras and switch Knurl Camera **On** in Settings (or via `knurl camera`).
5. Pick **Knurl Camera** in your meeting app. If the app was already open and cached its device list, restart it once after extension activation.

To uninstall later, turn Knurl Camera **Off** and run **Remove Camera Extension** (or `knurl camera uninstall`) before deleting `/Applications/Knurl.app`.

### Linux (`v4l2loopback`)

Install [v4l2loopback](https://github.com/v4l2loopback/v4l2loopback) **0.13.2 or later** (required for client-usage events) and create a writable loopback device labeled **`Knurl Camera`**:

```sh
sudo modprobe v4l2loopback video_nr=42 'card_label=Knurl Camera' exclusive_caps=1
```

Choose an unused `video_nr`. If `v4l2loopback` is already loaded, add a device rather than unloading active modules. Grant your user session ACL access to the loopback and physical camera nodes without running Knurl as root.

Current Linux backend limits:

- Supports USB cameras with a hardware serial number, index-zero V4L2 capture node, and uncompressed YUYV streaming (never matches by `/dev/videoN` index).
- MJPEG-only and serial-less USB webcams are not supported yet.
- With `exclusive_caps=1`, enable Knurl Camera and start Knurl **before** opening your call app.

## Choosing camera priority

Open **Camera** in `knurl-gui` (or **Camera Sources** from the menu bar) to drag cameras into priority order, toggle **Travel fallback** (built-in laptop camera on macOS), and turn the bridge **On**. Changes in the Camera tab save automatically.

Or configure from the CLI:

```sh
knurl camera list                           # names and private IDs, no video capture
knurl camera use "Desk Camera" "Laptop"     # set ordered allowlist
knurl camera fallback on                    # use built-in laptop camera when others vanish
knurl camera on                             # enable virtual camera in the manager
knurl camera off                            # disable without losing your source list
knurl camera clear                          # reset the entire camera section (sources, scenes, overlays)
```

- `sources` is a strict **allowlist** (up to 8 cameras). Saving sources alone does not turn video on until `enabled` is `true`.
- Keep printed camera IDs out of public dotfiles; USB camera IDs can include device serial numbers.
- On macOS, Knurl matches USB cameras by serial number when available and recognizes single serial-less USB models across ports, automatically repairing older port-based `mac:` IDs in Settings.

## Resolution and frame rate (macOS)

Under the live preview in `knurl-gui`, pick **720p**, **1080p**, or **4K** (16:9 center-cropped output) and **30 fps** (default) or **60 fps** (`camera.fps: 60`).

- **60 fps** is used for supported 720p and 1080p physical sources.
- At **4K** or with slower capture sources, Knurl automatically outputs 30 fps while remembering your preference.
- Meeting apps may negotiate a lower resolution or cap outbound frame rate on their end.

## Scene Studio (macOS)

Knurl Camera on macOS includes a real-time Core Image / Vision video pipeline controllable from the embedded preview in `knurl-gui`, the CLI, or hardware button bindings:

### Live preview and draggable overlays

Define up to **32 image overlays** (PNG, SVG, etc.) under `camera.overlays` with normalized `x` (`-1..2`), `y` (`-1..2`), `scale` (`0..4`), and `opacity` (`0..1`). In `knurl-gui`, drag overlays directly on the live preview and grab corner handles to resize them.

```sh
knurl camera overlay toggle logo
knurl camera overlay on lower-third
knurl camera overlay clear
knurl camera preview                 # open standalone live preview window
```

### Backgrounds

Choose `none`, `blur` (`strength` `0..40`), `color` (`#RRGGBB`), or `image` (`path`):

```sh
knurl camera background toggle       # toggles between blur and none
knurl camera background blur
knurl camera background none
```

### Color grading, `.cube` LUTs, mirror, and UVC controls

- **Per-camera software grading** (`camera.cameras.<id>.color`): `brightness` (`-1..1`), `contrast` (`0..4`), `saturation` (`0..4`), `hue` (`-180..180`), `temperature` (`-4000..4000`), `tint` (`-150..150`), `exposure` (`-4..4`), `sharpness` (`0..2`), plus `mirror` (`true`/`false`).
- **3D LUTs** (`camera.lut` or per-scene `lut`): point `path` at a `.cube` file with `intensity` (`0..1`).
- **Hardware UVC controls** (`camera.cameras.<id>.uvc`): `auto_focus`, `focus`, `auto_white_balance`, `white_balance`, `auto_exposure`, `exposure`, `zoom`, `brightness`, `contrast`, `saturation`, `sharpness`, `hue`, and `power_line`. Inspect supported ranges on your connected camera with:

```sh
knurl camera controls
knurl camera controls "usb:0fd9:0078:SERIAL"
```

### Digital framing and async face tracking

Configure framing globally (`camera.framing`) or per scene (`scenes.<name>.framing`):

- **`manual`:** Static digital crop with `zoom` (`1..4`), `pan_x` (`-1..1`), and `pan_y` (`-1..1`).
- **`follow`:** Smoothly pans to follow your face at your chosen `follow_zoom` (`1..4`) using asynchronous Apple Vision detection.
- **`auto`:** Dynamically adjusts both framing and zoom around detected faces.

### Scenes and hardware button bindings

Save up to **16 named scenes** combining a camera override, active overlays, background, LUT, and framing. Switch scenes from the CLI or bind them straight to your AU05 or MX Master 4:

```sh
knurl camera scene main
knurl camera scene next
knurl camera scene none
```

Supported button action strings:

- `camera:scene:<name>` / `camera:scene:next` / `camera:scene:none`
- `camera:overlay:<name>:toggle` / `on` / `off` and `camera:overlay:clear`
- `camera:background:toggle` / `none` / `blur` / `color` / `image`
- `camera:fallback:toggle` / `on` / `off`
- `camera:preview`

## Diagnostics and cadence validation

Run a foreground diagnostic bridge even when automatic camera startup is disabled (stop your running manager first):

```sh
knurl camera run
```

To verify real output frame rate and pixel movement on macOS without recording video, enable a 60 fps camera, close Settings and other clients, and run the cadence probe from the repository:

```sh
clang -fobjc-arc tests/cadence.m -framework AVFoundation -framework Foundation -framework CoreMedia -framework CoreVideo -o /tmp/knurl-cadence
/tmp/knurl-cadence 1920 60
/tmp/knurl-cadence 1280 60
/tmp/knurl-cadence 3840 30
```
