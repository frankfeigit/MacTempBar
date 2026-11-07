# MacTempBar

A tiny macOS menu bar app that shows **CPU temperature, GPU temperature, total system power and fan speed** — nothing else. No `sudo`, no helper, no kernel extension. One universal app for both Intel and Apple Silicon Macs.

[中文说明](README.zh-CN.md)

![MacTempBar screenshot](docs/screenshot.png)

```
CPU 52° GPU 48° 11W FAN 0
```

## Features

- **Four numbers in the menu bar** — CPU °, GPU °, system watts, fan RPM. Each can be hidden.
- **Popover with details** — current value, the sensor it came from, and a 10-minute sparkline per metric (one per fan).
- **All sensors** — CPU/GPU/ANE power split (Apple Silicon), per-core temperatures (Intel), SoC die temperature.
- **No root required** — everything is read with normal user privileges. The app never writes to the SMC and cannot change fan speeds.
- **Light on resources** — about 0.3–0.7 % CPU with the popover closed, ~60 MB memory.
- **Sleep-aware** — pauses while the Mac sleeps or the screen is locked; graphs show a gap instead of a fake line.
- **English / 中文**, °C / °F, refresh interval 1/2/5 s, launch at login.
- **Diagnostics export** — one click saves a JSON snapshot of all sensors, useful for adding support for new Macs.

## Requirements

- macOS 13 Ventura or later
- Intel or Apple Silicon Mac

## Install

1. Download `MacTempBar-x.y.z.zip` from [Releases](../../releases).
2. Unzip and move **MacTempBar.app** to **Applications**.
3. Open it. The app is signed with a Developer ID and notarized by Apple, so it opens normally.
4. Optional: open **Settings…** in the popover and turn on **Launch at login**.

## Tested Macs

| Mac | Model ID | Status |
|---|---|---|
| MacBook Pro 13" 2020 (Intel Core i5, 2 TB3 ports) | `MacBookPro16,3` | Tuned profile |
| MacBook Pro 14" M4 Pro | `Mac16,8` | Tuned profile |
| Mac mini M4 | `Mac16,10` | Tuned profile |
| Other Intel / Apple Silicon Macs | — | Heuristic fallback (usually works, may be less precise) |

Sensor names on Macs are undocumented and differ between models — even between Macs with the same chip. Macs without a tuned profile use generic rules. If the numbers look wrong on your Mac, please see [Help add your Mac](#help-add-your-mac).

## Where the numbers come from

| Metric | Source |
|---|---|
| CPU / GPU temperature | SMC temperature keys chosen per model; Apple Silicon falls back to IOHID die sensors |
| System power | SMC `PSTR` (whole-system power). If unavailable: battery telemetry, then Apple Silicon SoC energy counters (shown as "SoC") |
| Fan speed | SMC `F{n}Ac`. "Stopped" means the fan is genuinely off (normal on Apple Silicon laptops) |

The popover always shows which source is being used for each value.

## Help add your Mac

1. Open the popover → **Export Diagnostics…** and save the file.
2. Open an [issue](../../issues) with your Mac model and attach the JSON.

The file contains only hardware information (model identifier, CPU name, macOS version) and raw sensor readings. It contains no personal data, and the app never sends anything over the network — the file stays on your Mac until you choose to share it.

## Privacy

MacTempBar makes no network connections and collects no data.

## Why not on the Mac App Store?

Reading the SMC and using the IOReport / IOHID interfaces is not possible inside the App Sandbox, and some of these interfaces are private APIs. Both are required for App Store apps. MacTempBar is therefore distributed here, signed and notarized.

## Build from source

Requirements: Xcode (Swift 5.9+). No third-party dependencies.

```bash
git clone https://github.com/frankfeigit/MacTempBar.git
cd MacTempBar
swift build            # debug build
swift test             # unit tests
./scripts/build_app.sh # universal build/MacTempBar.app (ad-hoc signed)
open build/MacTempBar.app
```

A command-line probe is included for debugging:

```bash
swift run sensorprobe live 30          # print values every 2 s
swift run sensorprobe live 30 --debug  # include aggregation details
swift run sensorprobe dump --out d.json
swift run sensorprobe smc | grep '^T'  # raw SMC keys
```

Maintainers: `scripts/release.sh` builds, signs with a Developer ID, notarizes and staples. It needs `SIGN_IDENTITY` and a `notarytool` keychain profile; see the script header.

### Project layout

```
Sources/CSensors/     C layer: SMC, IOHID, IOReport, battery (all IOKit / private API calls)
Sources/SensorCore/   Decoding, model profiles, source selection, aggregation, sampler
Sources/MacTempBar/   Menu bar app (AppKit + SwiftUI + Swift Charts)
Sources/sensorprobe/  CLI probe
Sources/SensorCore/Resources/profiles/   Per-model sensor profiles (JSON)
docs/HARDWARE.md      Hardware notes and measurements
```

## Disclaimer

MacTempBar relies on undocumented macOS interfaces. A future macOS update may change or remove them. Readings are provided for information only, without any warranty.

## Acknowledgements

These projects and documents were valuable references: [Stats](https://github.com/exelban/stats), [macmon](https://github.com/vladkens/macmon), [iSMC](https://github.com/dkorunic/iSMC), and the [Asahi Linux SMC documentation](https://asahilinux.org/docs/hw/soc/smc/).

## License

[MIT](LICENSE) © 2026 frankfeigit
