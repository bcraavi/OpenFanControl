# Open Fan Control

A free, open-source native macOS SwiftUI application for real-time **AppleSMC** fan & temperature monitoring and automatic hysteresis-based fan control on Apple Silicon (and Intel) Macs.

![Open Fan Control Screenshot](assets/screenshot.jpg)

---

## Download

**[Download OpenFanControl.dmg (Latest Release)](https://github.com/bcraavi/OpenFanControl/releases/latest/download/OpenFanControl.dmg)**

*macOS 12.0+ (Monterey or later) · Apple Silicon · ~1 MB · Free & MIT Licensed*

1. Click the download link above to grab **`OpenFanControl.dmg`**.
2. Open the DMG and drag **OpenFanControl** into your **Applications** folder.
3. Since this build is ad-hoc signed (not Apple notarized), on first launch **right-click → Open** (or run `xattr -cr /Applications/OpenFanControl.app` in Terminal).
4. *(Optional)* Click **Enable Fan Control** once inside the app to authorize live fan speed adjustments.

You can also browse all versions on the [Releases page](https://github.com/bcraavi/OpenFanControl/releases).

---

## Features

- **Real-time Fan & Sensor Monitoring (No Root Required)**
  - Displays live fan speeds (`Min / Current / Max RPM`) with animated fan icons.
  - Reads AppleSMC & IOHID thermal sensors directly (Airport Proximity, Battery, Battery Gas Gauge, CPU Core Average, CPU Performance Cores, CPU Super Cores, GPU Clusters, Power Manager Die Average, Power Supply Proximity, Trackpad, Trackpad Actuator, and SSD).
  - Dynamically detects your Mac model identifier (`hw.model`) and SSD name.
- **Smart Auto-Cool Hysteresis Rule (`> 65°C → ≤ 48°C`)**
  - Automatically spins up fans whenever **any** monitored sensor exceeds your **Start above** threshold (default `65°C`—clears normal Apple Silicon idle bursts).
  - Keeps cooling until **all** monitored sensors drop at or below your **Stop at/below** threshold (default `48°C`, giving a 17°C hysteresis gap).
  - Defaults to quiet **Smart ramp** with a `20s` minimum hold time (also supports **Full blast** and **Fixed speed (%)**).
  - Shows a clear **manual preset override banner** whenever a preset like `Full blast` overrides Automatic control.
  - Includes a lightweight **real-time temperature history sparkline** (Peak & CPU average vs. Start/Stop threshold lines).
  - Minimum hold duration to prevent rapid cycling, per-sensor exclusion checkboxes, and a built-in cooling event log.
  - Native macOS notifications with custom icon and status emojis (`❄️ Auto-Cool Active`, `✅ Auto-Cool Complete`).
- **Editable Custom Presets (Up to 10 Total)**
  - Create, edit, save, rename, duplicate, delete, export, and import up to **10 total presets** (via the `•••` menu or **Preferences → Presets**).
  - Includes built-in **Automatic** and **Full blast** presets plus editable **Quiet** and **Heavy Load** starter presets (leaving 6 slots for your own).
- **Per-Fan Custom Control**
  - Set each fan to **Auto**, a **Constant RPM**, or a **Sensor-based linear curve**.
- **Native Menu Bar App**
  - Shows live temperature and fan RPM in the menu bar with a popover for quick preset switching, Auto-Cool toggle, and **Cool Now / Stop Now**.
  - **Hide to menu bar** keeps monitoring quietly in the background.
- **Safety First**
  - Restores automatic Apple system fan control when quitting the app (configurable in Preferences).

---

## Requirements

- macOS 12.0 (Monterey) or later
- Apple Silicon (tested on `Mac17,8` running macOS 27.3) or Intel Mac
- Xcode / Swift Command Line Tools (`swift`, `swiftc`, `iconutil`, `codesign`)

---

## Build from Source

```bash
git clone https://github.com/bcraavi/OpenFanControl.git
cd OpenFanControl
chmod +x build_app.sh
./build_app.sh
open build/OpenFanControl.app
```

`build_app.sh` compiles both the SwiftUI app (`OpenFanControl`) and the minimal privileged SMC writer (`smc-helper`), generates `AppIcon.icns`, bundles everything into `build/OpenFanControl.app`, and ad-hoc signs it.

---

## Enabling Fan Speed Writes (Optional)

Reading temperatures and fan RPM works immediately with **no password**.

To let Open Fan Control actively adjust fan speeds:
1. Click **Enable Fan Control** in the top toolbar once.
2. Approve the macOS administrator prompt. This installs the tiny `smc-helper` binary to `/Library/PrivilegedHelperTools/openfancontrol-smc-helper` (root-owned, space-free path) and adds a scoped `/etc/sudoers.d/openfancontrol-smc-helper` rule so future adjustments don't prompt again.

### Apple Silicon SMC Key Support
`smc-helper` writes the appropriate fan mode key depending on hardware generation:
- Lowercase `F0md` / `F1md` (modern Apple Silicon, e.g., `Mac17,8`)
- Uppercase `F0Md` / `F1Md` (older Macs)
- Optional `Ftst` unlock key when present

---

## Project Structure

```text
OpenFanControl/
├── Package.swift
├── build_app.sh
├── generate_icon.swift
└── Sources/
    ├── OpenFanControl/
    │   ├── OpenFanControlApp.swift     # App entry point, Window & MenuBarExtra
    │   ├── MainWindowView.swift        # Split fan + sensor UI & Auto-Cool card
    │   ├── Dialogs.swift               # Custom fan control, Preferences & Help
    │   ├── MenuBarView.swift           # Menu bar popover
    │   ├── FanMonitorViewModel.swift   # Polling, hysteresis engine, presets, logs
    │   ├── FanControlService.swift     # Privileged helper installer & bridge
    │   ├── SMCService.swift            # 80-byte AppleSMC & IOHID reader
    │   └── Models.swift                # Data models & defaults
    └── SMCHelper/
        └── main.swift                  # Minimal root-privileged AppleSMC writer
```

---

## Contributing

Issues and pull requests are welcome! Ideas for future improvements:
- Support for additional Intel & Apple Silicon Mac sensor key mappings
- Sparkline temperature history graphs
- Per-app cooling profiles
- Developer ID notarization & Homebrew Cask

---

## Disclaimer

This software interacts directly with low-level AppleSMC keys. While it restores automatic fan control on exit and enforces hardware min/max RPM bounds, use it at your own risk.

## License

[MIT](LICENSE)
