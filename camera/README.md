# Knurl Camera

Experimental 1280×720 video bridge. Select **Knurl Camera** in your call app, not a physical device. The normal Knurl manager handles the bridge, including after docking or undocking. Closing Settings doesn't stop it. Quitting the manager does.

## Choose your cameras

Open **Camera Sources** from the menu or **Camera** in `knurl-gui`. Refresh and add the desk camera first. Only add the laptop camera if you want automatic fallback to it during a call. Choose **Enable camera** and **Save**. Existing lists stay disabled until you opt in. The CLI equivalent is:

```sh
knurl camera list
knurl camera use "UVC Camera"             # replace with your actual camera name
knurl camera use "Desk" "Laptop"          # replace the whole list in one command
knurl camera on                          # persist opt-in for the manager
knurl camera off                         # keep sources but disable the bridge
knurl camera --config /path/to/config.json list
```

`list` doesn't capture video. Names are accepted only when unambiguous. Use the printed identifier instead when names collide. Redirected output is JSON. The editor and CLI save the same ordered list, for example `{"camera":{"sources":[{"id":"usb:1234:5678:414243","name":"Desk"}]}}`. Real identifiers are private; keep them out of public dotfiles. Older Knurl versions don't understand this section.

The list is an allowlist, not a search by label. When a client needs video the worker checks for eligible sources about once a second. An unavailable or busy source is retried after a short cooldown. An empty or unreadable list stops capture. `knurl camera clear` removes all approvals. During a call, missing video is replaced with black, never a recording. The picture is center-cropped to 16:9. No microphone is involved.

## macOS 15+ (Apple Silicon)

The signed **Knurl.app** contains the menu, CLI, editor and Core Media I/O Camera Extension. Neither an ad-hoc CLI signature nor installing the Homebrew formula grants the entitlements. The app must stay in `/Applications`.

1. Open `/Applications/Knurl.app`.
2. Choose **Set Up Camera Extension** in the menu (or `knurl camera install`). Allow the extension in **System Settings > General > Login Items & Extensions > Camera Extensions**. Admin approval is required.
3. Choose cameras, enable and save. Select **Knurl Camera** in your meeting app. Allow camera access if prompted. If the app cached its device list, reopen it after extension activation.
4. To remove the extension, disable the camera, save, then choose **Remove Camera Extension** (or `knurl camera uninstall`) before removing the app.

The extension advertises a fixed device and stream identity. It requests frames from the host only while clients use its output. The host reads the current user's config and owns AVFoundation capture. Virtual cameras are excluded. Knurl uses a USB serial when it can uniquely associate it with a camera, otherwise AVFoundation's device ID. If multiple indistinguishable cameras are attached or an identifier changes without a stable serial, reselect the source rather than trusting another device by name.

### Building the signed host

On the Mac that already signs your apps, unlock the login keychain and run `make signing-check`. This reads the available Developer ID Application identities and locally installed profiles, without exporting a key, contacting Apple or changing anything. If there are multiple certificates, set `KNURL_TEAM_ID` or set `KNURL_SIGN_IDENTITY` to the certificate fingerprint.

Once the check passes, run `make signed-app`. The command uses the local keychain and selects the newest matching installed profiles. It fetches the pinned Blood compiler into a temporary directory if Blood isn't installed. It doesn't upload, install or activate anything. A certificate for another app can be reused, but its app-specific profiles cannot.

For distribution, `KNURL_NOTARY_PROFILE=your-profile make notarize` explicitly submits the signed build to Apple using an existing `notarytool` Keychain profile. It staples and validates the ticket before producing `dist/Knurl.app.zip`. Keep keys and credentials out of source control. For automated releases, see [CI signing](../packaging/README.md#macos-app-and-cask).

From the repo root with Blood 0.0.28 and Xcode, `make app` builds `dist/Knurl (local).app` if no signing variables are set. It supports local menu testing but **not** extension activation or distribution. To make an installable build, provision these two explicit Apple identifiers under the same team:

| Target | Identifier | Capabilities |
| --- | --- | --- |
| Host | `com.github.nicknisi.knurl.camera` | System Extension installation, Camera, App Groups |
| Extension | `com.github.nicknisi.knurl.camera.extension` | App Sandbox, App Groups |

Use the same app group `<TEAM_ID>.com.github.nicknisi.knurl.camera` for both targets. Keep private keys and provisioning profiles outside the repo. Set the variables below to your local signing identity and matching profiles. Increment the build number for each replacement.

```sh
export KNURL_TEAM_ID=YOURTEAMID
export KNURL_SIGN_IDENTITY="Developer ID Application: Your Name (YOURTEAMID)"
export KNURL_APP_PROFILE=/private/path/host.provisionprofile
export KNURL_EXTENSION_PROFILE=/private/path/extension.provisionprofile
export KNURL_BUILD=1
make app
```

The result is `dist/Knurl.app`. Use Apple's normal signing and notarization process for distribution. See [Creating a camera extension](https://developer.apple.com/documentation/coremediaio/creating-a-camera-extension-with-core-media-i-o) and [activating system extensions](https://developer.apple.com/documentation/systemextensions/installing-system-extensions-and-drivers). No system security settings need to be disabled.

## Linux

Install [v4l2loopback](https://github.com/v4l2loopback/v4l2loopback) with client-usage events (0.13.2 or later) and configure one writable output named **Knurl Camera**. For a fresh system with the module not already loaded, an administrator can use:

```sh
sudo modprobe v4l2loopback video_nr=42 'card_label=Knurl Camera' exclusive_caps=1
```

Pick a free video number. If the module is already in use, add a separate device instead of unloading it. Grant your user access to the output and selected camera nodes using normal session ACLs. Don't run Knurl as root.

The current backend supports USB cameras with a serial number, index-zero V4L2 capture node and uncompressed YUYV streaming. It does not use `/dev/videoN` as a camera identity. MJPEG-only and serial-less devices aren't supported. The loopback stays open across source changes. With `exclusive_caps=1`, enable the bridge and start Knurl **before** opening the meeting app. If the loopback is removed, restore it and save Settings again to retry.

For diagnostics only, `knurl camera run` explicitly starts a foreground bridge with the saved sources even if automatic startup is off. Stop the existing manager before using this command. Ctrl+C stops the diagnostic bridge.

## Validation

`make test` exercises source choice, disconnect, fallback, return under a changed name, unknown devices, saving, idle shutdown and synthetic frames. It doesn't install a system extension, load a module or turn on a camera. For hardware acceptance, verify in a live preview that the virtual device stays selected through unplug/replug and sleep/wake, that no unapproved camera is selected, and that closing the last preview stops capture.
