# Lights — Bluetooth LE control for `IOTBT3FA`

Native Swift/CoreBluetooth tools to control the Christmas lights (`IOTBT3FA`) from this Mac.

Two front ends share the same verified protocol:

- **`LightsControl.app`** — SwiftUI control panel (power, brightness slider, color picker/swatches, scenarios, native animations, live software-rendered animations)
- **`Lights.app`** — command-line tool (`state`, `on`, `off`, `rgb`, `color`, `white`, `raw`, `scan`)

## GUI app — LightsControl.app

```bash
cd /Users/hamabama/Desktop/projects/vps/lights
open LightsControl.app          # or: open -n LightsControl.app
```

The app auto-connects to `IOTBT3FA` on launch (status pill in the header shows
Searching / Connecting / Connected, with a retry button if it drops) and keeps the
state in sync with periodic `EA 81 8A 8B` queries.

Controls:
- **Power card** — click the card to switch the lights on/off.
- **Brightness** — slider 1–100%. The level is kept across every mode: switching
  scenarios, animations, colors or power cycles never resets it, and it is applied
  to whichever effect is active (static patterns, native animations and live
  animations alike). The slider is the local source of truth and is saved on this
  Mac; the lamp's reported brightness is ignored after the first run because it is
  stale/unreliable while patterns and animations are running.
- **Color** — system color picker plus 10 swatches (8 colors, warm white, cool white).
  Choosing a swatch turns the lights on if they are off.
- **Effects** — three tabs:
  - **Scenarios** (static): *Red & Green* (alternating across the 20 segments),
    *Rainbow*, *Warm White*, *Cool White*, *Ocean*, *Candle*.
  - **Native** (`E1 01` lamp animations, verified on this device):
    *Christmas* (Streamer), *Party* (Streamer), *Fireworks*, *Northern Lights*
    (Meteor), *Twinkle* (Twinkling stars), *Candy Cane* (Chase), *Rainbow Flow*
    (Running water), *Breathe*, plus custom-authored palettes: *Fire & Ice*
    (Streamer), *Sunset* (Wave), *Galaxy* (Meteor), *Snowfall* (Twinkling stars).
    **Speed** (1–100%) resends the active native animation at the new speed.
  - **Live FX** (software-rendered on this Mac at 20 fps and painted onto the lamp
    point by point with `E1 0D` live-brush commands): *Rainbow Wave*, *Comet*
    (white-hot head with fading tail), *Knight Rider* (red scanner bouncing),
    *Police* (red/blue strobe), *Twinkle* (random sparkles), *Fire* (flickering
    warm fire), *Plasma* (flowing magenta/cyan wave), *Theater Chase* (multi-color
    running chase). Only LEDs whose color actually changed are repainted each
    frame, and LEDs sharing a color are updated in one masked command, which is
    what makes the motion smooth on this lamp (`E1 03`/full `E1 04` frames are
    processed too slowly, roughly once a second). **Speed** scales how fast the
    pattern advances; brightness changes are applied to the next frame.
  Selecting any effect turns the lights on. Switching to a scenario/color/native
  animation stops the live stream (and pauses on power-off, resuming on power-on).

Notes:
- Keep only one controller connected at a time. Quit the GUI app before running CLI
  commands from `Lights.app` (the lamp accepts a single BLE connection).
- Debug log: `/tmp/LightsControl.log` (connection events and TX frames).
Python `bleak` is not usable here (system Python 3.9.6, pyobjc won't build), so `lights.swift`
talks to CoreBluetooth directly inside a signed `Lights.app` bundle (Bluetooth TCC permission
requires a real app bundle launched with `open`, not a bare executable).

## Android PWA — `web/`

`web/` is a static Web Bluetooth PWA (no build step, no backend) that ports the
GUI to the phone: power, brightness, a color picker with **saved custom colors**
(tap *Save color*, *Edit* to remove; stored in `localStorage` as `lights.colors`),
6 scenarios, 12 native `E1 01` animations and the 8 software Live FX animations
(the same `E1 04` base + `E1 0D` point-paint algorithm at 20 fps).

- **Auto-connect:** on launch the PWA silently reconnects to the lights this
  origin was already allowed to use (`navigator.bluetooth.getDevices()`), and
  otherwise arms a one-tap connect: the first tap anywhere opens Chrome's device
  chooser filtered to `IOTBT3FA` / service `FFFF`. It also reconnects on
  `gattserverdisconnected` and when the app returns to the foreground.

- **Live URL:** <https://hamabama.github.io/lights/>
- **Install:** open the URL in **Chrome on Android** once, tap the menu →
  *Install app* / *Add to Home screen*. A service worker caches the whole app
  shell, so afterwards it launches from the home-screen icon and runs fully
  offline with no laptop or server needed. Brightness/speed are saved in
  `localStorage`.
- **iPhone:** Safari/WebKit has no Web Bluetooth. The same HTTPS page works in
  the free **Bluefy** browser (or the beacio Safari extension); a Home-Screen
  PWA shortcut from Safari will not have Bluetooth access.
- **Why not serve from the laptop?** Web Bluetooth and PWA install need a
  trusted HTTPS secure context. Plain `http://<mac-lan-ip>:port` does not work
  (unless you use Chrome's insecure-origin dev flag or USB `adb reverse` to
  `http://localhost`). GitHub Pages gives a stable HTTPS URL for free.
- **Updating:** edit files in `web/`, bump `CACHE` in `web/sw.js`, commit, then
  run `./deploy-web.sh` to publish `web/` to the `gh-pages` branch. On the
  phone, reopen/reload the app twice so the new service worker takes over.
- **Debugging:** expand *Debug log* in the app (shows the same TX/RX lines as
  the Mac app); `chrome://inspect` on a desktop with USB debugging also works.
- Files: `web/index.html`, `web/styles.css`, `web/app.js` (BLE + UI),
  `web/protocol.js` (frame builders/parsers), `web/effects.js` (presets + Live
  FX renderer/painter), `web/sw.js` (offline cache), `web/manifest.webmanifest`,
  `web/icons/` (192/512/maskable icons derived from `assets/AppIcon-1024.png`).

## Device

- Name: `IOTBT3FA`
- CoreBluetooth peripheral UUID: `2F5E43C7-2394-5F08-F9E5-443CBF82A1C5`
- Surplife product ID `173` (`0xAD`), segment-family IOTBT controller (20 LEDs)
- GATT: service `FFFF` — `FF01` write/writeNR (commands), `FF02` notify (state); `FE00` has `FF11`/`FF22` (unused)
- Only one BLE connection at a time; run commands sequentially.

## Usage

Always launch via the app bundle and wait for it to exit:

```bash
cd /Users/hamabama/Desktop/projects/vps/lights

# Read current state (power, mode, hue, sat, brightness, white, LEDs)
rm -f /tmp/lights.out && open -n -W Lights.app --args state --out /tmp/lights.out && cat /tmp/lights.out

# Power
open -n -W Lights.app --args on
open -n -W Lights.app --args off

# RGB color, optional brightness 0-100 (default 100)
open -n -W Lights.app --args rgb 255 100 0 80

# HSV color: hue 0-359, saturation 0-100, brightness 0-100
open -n -W Lights.app --args color 120 100 50

# White / CCT mode: brightness 0-100
open -n -W Lights.app --args white 70

# Optional: number of segments in the E1 03 color frame (default 20; use --segments N)
open -n -W Lights.app --args --segments 10 color 0 100 100

# Raw payload probe (family 0x0a by default; --family 0x0b, --bias N available)
open -n -W Lights.app --args raw 818a8b96 --family 0x0a
open -n -W Lights.app --args raw e1030014000014a13c6432... --family 0x0a

# Scan nearby BLE devices for 10s
open -n -W Lights.app --args scan 10 --out /tmp/scan.out
```

Every command writes diagnostic lines (frames, RX, decoded `STATE`) to the `--out` file
(default `/tmp/lights.out`) and to stdout.

Notes:
- `color`/`rgb`/`white`/`on`/`off` automatically append a state query after the write.
- The state notification received first may reflect the state from *before* the write
  (the query can be answered while the device is still applying a command). If you need
  certainty, run `state` again after the command completes.
- `rgb` converts RGB to HSV in Swift (hue in degrees, sat 0-100) and sends the same
  `E1 03` segment frame as `color`.

## Rebuild

After editing `lights.swift` (CLI):

```bash
./build-cli.sh
```

After editing `LightsUI.swift` (GUI):

```bash
./build-ui.sh
```

Both scripts run `swiftc` with the needed frameworks (`-framework CoreBluetooth
-framework Foundation` for the CLI; `-framework SwiftUI -framework AppKit
-framework CoreBluetooth -framework Combine` with `-parse-as-library -swift-version 5`
for the GUI) and then ad-hoc sign the binary and the app bundle.

(`swiftc` prints harmless "will never be executed" warnings about the `Never`-returning
`finish()` in `lights.swift`; only actual `error:` lines matter.)

Bundle layout: `Lights.app/Contents/Info.plist` (bundle id `local.lights.ctl`,
`NSBluetoothAlwaysUsageDescription` set), `Lights.app/Contents/MacOS/lights`.
The root `Info.plist` belongs to the earlier scanning bundle.

## Protocol summary (as verified on this device)

Frames written to `FF01` without response:

```
00 <seq> 80 00 <declared_len BE16 = payload_len> <payload_len+1> <family> <payload>
```

`family=0x0A` is used for everything on this lamp (0x0B is ignored/does not apply).
Responses on `FF02` wrap the state as inner payload after the 8-byte header:
`EA 81 <addr?> 00 <product=AD> 0A <power 23/24> <mode> <sub> ...`
State bytes: `[4]=product`, `[6]=power (0x23 on / 0x24 off)`, `[7]=mode`,
`[11..12]` packed hue/sat (`(hue << 7) | sat`), `[13]=brightness 0-100`,
`[15]=white brightness`, `[18]=LED count`.

Commands:

| Action | Payload |
|---|---|
| State query | `EA 81 8A 8B` |
| Power on/off | `3B 23/24 00 00 00 00 00 00 00 00 00 00 00 <checksum>` (checksum = low byte of sum of first 13 bytes) |
| Color (segment) | `E1 03 00 <n> 00 00 <n>` + `n × (A1 <(hue<<7|sat) hi> <lo> <brightness>)` (default `n=20`; the per-record byte is per-segment brightness 0–100, scaled from the master slider — this is what the live animations vary for fades/off segments) |
| White / CCT | `3B B1 00 00 00 <cct 0-100> <brightness> 00 00 1E 00 00 <checksum>` (switches state to mode `0x25`) |
| Animation | `E1 01 00 <brightness> <model> <modelExpand> <direction> <density> <speed> 00 A1 00 00 00 <n> n × (A1 <(hue<<7\|sat) hi> <lo> <value>)` — native lamp animation; state then reports mode `0x25`, sub-mode = animation model, byte 9 = speed |
| Pixel base (Scribble) | `E1 04 00 00 01 50 32 00 <count>` + `count × (00 <hue/2> <sat> <value> 64)` — clears the strip and enters pixel-drawing mode (`0x66`); sent once when a Live FX animation starts |
| Paint points (live brush) | `E1 0D 00 01 50 32 00 <(hue<<7\|sat) hi> <lo> <value> 64> <mask ceil(n/8) bytes>` — paints the masked LEDs one color (hue full 0-359, value 0-100); LEDs outside the mask keep their color. No state reply; state mode is `0x66` |

Reference Python implementation and upstream docs are under `ref/`
(`protocol.py`, `framing.py`, `client.py`, `curtain_c2.py`) and the cloned repo at
`/tmp/surplife-repo` (upstream: `NathanBland/ha-surplife-ble`, `8none1/lednetwf_ble` protocol docs).

## Files

- `LightsUI.swift` — SwiftUI GUI controller source (`LightsControl.app`)
- `LightsControl.app/` — built GUI app bundle (bundle id `local.lights.ctl`)
- `AppIcon.icns`, `assets/AppIcon-1024.png` — app icon (copied into the bundle by `build-ui.sh`)
- `web/`, `deploy-web.sh` — Android Web Bluetooth PWA source and its GitHub Pages deploy script
- `lights.swift` — CLI controller source (`Lights.app`)
- `Lights.app/` — built CLI bundle used for scripted commands
- `build-ui.sh`, `build-cli.sh` — rebuild + re-sign scripts
- `scan.swift`, `inspect.swift`, `LightsBLE.app`, `InspectBLE.app`, `scan` — earlier BLE scan/inspection artifacts (not needed for control)
- `Info.plist` — original scan bundle plist
- `ref/` — upstream protocol reference code
