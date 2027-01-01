# Knurl configuration editor

Standalone Blood 0.0.28 desktop package (`ui`, `ui.app`). From the repository root:

```sh
make gui
./gui/knurlgui example.json
```

**Entry point:** `knurlgui [PATH]` (`knurl-gui` after install). The first argument is the JSON file, not a directory. Without it, the editor uses `$XDG_CONFIG_HOME/knurl/config.json` or `$HOME/.config/knurl/config.json`. No running daemon is required. Validation is local; `exec:` actions are never run. Build from the repo root with `make gui` to include the shared worker and companion CLI.

- **Lights** uses the companion `knurl` executable next to the installed editor (or in the project root when developing). **Find lights** adds discovered Elgato panels to your draft. Save first, then **Refresh** to read their current state. Select one or all and use the power and level controls. These commands act immediately, independent of Save. See [Key Lights](../README.md#elgato-key-lights) for network requirements.

- **Camera** lists physical sources without opening a capture session. **Add**, **Move up**, and **Remove** edit the saved priority order. Refreshing the list doesn't remove offline cameras. Choose **Enable camera** and save to let a running manager handle the bridge. Disable it to stop the bridge without forgetting your sources. Removing the last source also disables it. See [Knurl Camera](../camera/README.md) for one-time setup.

- Choose AU05 or MX Master 4 to map controls visually on the device diagram. Click any button, wheel, or gesture direction, then record a keyboard shortcut or choose a preset, mouse action, light action, or command. App overrides inherit unmapped controls from Defaults. Enter the app ID, not a display label.
- Hardware & Sensitivity sliders live right below the MX Master 4 diagram and apply across apps. Selecting **Keep** omits a setting; **Off** explicitly writes `false`.
- Tab / Shift-Tab move focus. Enter or Space activates buttons. Cmd-Enter validates, Cmd-S saves (Ctrl outside macOS).
- Only Save writes. Closing discards unsaved edits. Missing files start empty. The editor checks for external changes before atomic replacement (private file mode). Reopen to load external edits.
- Use the device-keyed format, e.g. `{"au05":{"keys":{"voice":"fn"}},"mx4":{"dpi":1600}}`. The editor follows existing dotfile symlinks and shows the resolved path. Invalid files, unsupported settings, dangling links and old flat profiles open read-only.

## Linux renderer

The editor (not the daemon) needs a Vulkan driver, desktop development packages and **wgpu-native v29**. Blood supports headless tests without the renderer, so a successful `blood test` alone does not mean a window can open. Use `make gui` to check the renderer. See [Blood's UI requirements](https://github.com/anomalyco/blood/blob/v0.0.28/pkg/ui/README.md).

On Debian 13, start with `clang`, `make`, `git`, `libc6-dev`, `linux-libc-dev`, `libwayland-dev`, `libxcb1-dev`, `libxkbcommon-dev`, `libxkbcommon-x11-dev`, `libfreetype6-dev`, `libharfbuzz-dev`, `libfontconfig1-dev`, `libvulkan-dev`, a font such as `fonts-dejavu-core`, and an appropriate Vulkan driver. Install v29 headers and the shared library in the system toolchain search paths. For example, to prepare the verified upstream files with `gh` and `unzip`:

```sh
case "$(uname -m)" in
  aarch64) digest=015fcdf1dbae82e614a783cc38017e5399ae0927a889fe9b69c9b664bc61b47a ;;
  x86_64)  digest=95a4d90c071005a98d03eab348beaa6b07e16eb00d1dcdb9f8348f75eb97ec5a ;;
  *) echo "Check upstream for your architecture"; exit 1 ;;
esac
archive="wgpu-linux-$(uname -m)-release.zip"
gh release download v29.0.1.1 --repo gfx-rs/wgpu-native --pattern "$archive"
echo "$digest  $archive" | sha256sum -c - && unzip "$archive" 'include/*' 'lib/*.so' -d wgpu
```

If your distribution doesn't provide these files, an administrator can install `wgpu/include/webgpu/*.h` in `/usr/local/include/webgpu/` and `wgpu/lib/libwgpu_native.so` in `/usr/local/lib/`, then run `ldconfig`. Don't overwrite a different system version. `ldd gui/knurlgui` should resolve `libwgpu_native.so`. The graphics driver may reserve significant memory while the editor is open. Close the window after saving; Knurl runs independently.
