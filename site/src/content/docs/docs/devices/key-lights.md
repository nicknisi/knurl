---
title: Elgato Key Lights
description: Discover and control Elgato Key Lights over your local network via CLI, button bindings, and knurl-gui without Control Center.
---

Connect your provisioned Elgato Key Lights to the same local network as your computer. Knurl communicates with them directly over bounded local HTTP calls only when you run a command, adjust a slider in `knurl-gui`, or press a bound button.

No background daemon or Elgato Control Center app is needed, and `knurl run` never polls the network while idle.

## First-time discovery

Run `knurl lights` (or jump straight to `knurl lights toggle`) in an interactive terminal:

```sh
knurl lights
```

When no lights are saved yet, Knurl discovers Elgato `_elg._tcp` services on your LAN, lists the panels it found, and asks once to confirm saving them into `~/.config/knurl/config.json`.

- If your first command is an action like `knurl lights toggle`, typing `y` saves the discovered lights and performs the toggle.
- Declining leaves both your config and the lights untouched.
- Non-interactive scripts never prompt, never auto-save new devices, and never control unconfirmed lights. Run `knurl lights` once in a terminal before scripting.

## CLI commands

Omit the light alias to target all saved lights together:

```sh
knurl lights                             # status and first-run setup
knurl lights toggle                      # turn all on if any reachable light is off
knurl lights on                          # turn all lights on
knurl lights off                         # turn all lights off
knurl lights brightness 60               # 1 to 100 percent
knurl lights temperature 4500            # 2900 to 7000 Kelvin
knurl lights left status                 # query one saved alias
knurl lights left on
knurl lights right brightness 60
knurl lights all off                     # equivalent to: knurl lights off
knurl lights discover                    # print private JSON map without saving
knurl lights --config /path/to/config.json left status
```

### Terminal vs piped JSON output

- In a terminal, `knurl lights` formats power, brightness, and approximate Kelvin readouts cleanly.
- When stdout is piped or redirected, Knurl emits machine-readable JSON.
- `knurl lights discover` always prints JSON without modifying your config.
- One unreachable light never blocks commands from reaching your other saved lights. If any targeted panel fails, Knurl exits with a nonzero status so scripts can inspect per-light `status`.

## Configuration format

You can save up to **8 aliases** using ASCII letters, digits, and hyphens (excluding `all` and `discover`, and not starting or ending with `-`):

```json
{
  "lights": {
    "left":  { "host": "panel-a.local", "port": 9123, "serial": "EXAMPLE01" },
    "right": { "host": "panel-b.local", "port": 9123, "serial": "EXAMPLE02" }
  }
}
```

- **Keep hostnames and serials private:** Exclude your `lights` block from public dotfile repositories.
- **DHCP-safe hostnames:** Storing `.local` Bonjour/mDNS hostnames survives router IP lease changes. If a panel's hostname itself changes, run discovery again (in `knurl-gui`, **Key Lights > Find lights** merges by serial without erasing existing aliases or temporarily offline panels).
- **Serial verification:** Before writing any change, Knurl queries `/elgato/accessory-info` and verifies the product and `serialNumber` match your config so DHCP/mDNS mix-ups cannot hit a different device. This is a safety check, not authentication; use Key Lights on a trusted LAN.
- **Approximate Kelvin:** Elgato hardware reports color temperature in reciprocal mireds, so reported Kelvin values are rounded approximations. Changing brightness or temperature sends only that single property.

## Binding lights to hardware buttons

Bind any AU05 or MX Master 4 button to control saved lights:

- `light:all:toggle`
- `light:left:on` / `light:left:off`
- `light:right:brightness:60`
- `light:all:temperature:4500`

Bind light actions to buttons rather than rapid wheel ticks. Knurl executes light HTTP calls off the input loop so an offline panel cannot delay key releases; overlapping light requests from the same process are ignored while one is already in flight.

## Platform notes

- **macOS:** Discovery uses native Bonjour (`_elg._tcp`). Allow **Local Network** access if macOS prompts.
- **Linux:** Discovery uses `avahi-browse` (`avahi-daemon` + `avahi-utils`) and requires `.local` resolution (such as `libnss-mdns`).
- Initial Wi-Fi setup, firmware updates, and network reconfiguration are not part of Knurl.
