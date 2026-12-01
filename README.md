# EnergyFlow

A lightweight, native macOS menu bar app that replaces the built-in battery icon and displays a live, animated energy flow diagram (**Incoming**, **Battery**, **System Usage**, and **USB-C Outgoing**).

## Features

- **Native macOS Menu Bar Icon**: Filled-pill battery template icon with proportional charge level, knocked-out bold rounded percentage digits, optional left-side charging bolt, and an **Icon + Watts** mode.
- **Live Animated Energy Flow Diagram**: 60 fps flow visualization that dynamically hides unused sources/drains and smoothly morphs its layout as you plug or unplug chargers and external USB-C devices.
- **Real-Time Hardware Telemetry (1s polling)**:
  - Reads live Apple Silicon SMC sensors (`PSTR` system power, `PDTR` charger input, and `PU0R`–`PU5R` USB-C port outgoing power), with automatic fallback to `AppleSmartBattery` `PowerTelemetryData` and `IOUSBHostDevice`.
  - Live charging/discharging time estimates with smoothed fallback calculation when macOS is recalculating.
- **Battery Details & Controls**:
  - Battery health percentage, cycle count, and temperature.
  - Interactive **Low Power Mode** toggle.
  - **Menu Bar** display mode picker (**Icon Only** / **Icon + Watts**).
  - **Launch at Login** toggle (`SMAppService`).
- **Low Overhead**: Pauses 60 fps animations whenever the popover is closed, caches menu bar icon renders, and caches SMC key metadata.

## Requirements

- macOS 14.0 (Sonoma) or later
- Swift 5.10+ (Xcode or Command Line Tools)
- Apple Silicon Mac recommended for 1-second SMC power telemetry (`PSTR`, `PDTR`, `PU*R`)

## Build & Run

```bash
./scripts/build_app.sh
open EnergyFlow.app
```

This compiles a release binary, generates `AppIcon.icns`, packages `EnergyFlow.app`, and ad-hoc signs the bundle.

To move it into your Applications folder:

```bash
cp -R EnergyFlow.app /Applications/
open /Applications/EnergyFlow.app
```

> **Tip:** To hide the built-in macOS battery icon so EnergyFlow replaces it cleanly, go to **System Settings → Control Center → Battery** and turn off **Show in Menu Bar**.

## License

MIT
