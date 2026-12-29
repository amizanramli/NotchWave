<div align="center">

# NotchWave

**A native macOS Dynamic Island embedded directly into your MacBook notch — with live system-wide audio visualization, a CRT oscilloscope, and a ~15 MB memory footprint.**

[![macOS](https://img.shields.io/badge/macOS-15.0%2B-000000?logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?logo=swift&logoColor=white)](https://swift.org/)
[![Dependencies](https://img.shields.io/badge/dependencies-zero-brightgreen)](#architecture)
[![Memory](https://img.shields.io/badge/RAM-~15%20MB-0ea5e9)](#why-notchwave)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![PRs Welcome](https://img.shields.io/badge/PRs-welcome-ff69b4.svg)](CONTRIBUTING.md)

**If you enjoy NotchWave, please consider giving it a ⭐ Star and a 🍴 Fork — it helps others discover the project and keeps development going!**

[Features](#features) • [Quick Start](#quick-start) • [Configuration](#configuration) • [Architecture](#architecture) • [Contributing](#contributing)

</div>

<p align="center">
  <img src="docs/assets/01-hero-social-preview.png" alt="NotchWave — Native macOS Dynamic Island with live audio visualization and CRT oscilloscope" width="100%" />
</p>

---

## Why NotchWave?

Most Dynamic Island apps for macOS run heavy web views or background polling loops that quietly eat hundreds of megabytes of RAM. **NotchWave** is built with pure **Swift 6.2 + AppKit + Core Audio + Accelerate (vDSP)** and **zero third-party dependencies**:

- **~15 MB physical memory footprint** (down from 39 MB after removing `CoreImage`, persistent URL caches, and idle allocations)
- **0.0% idle CPU** — the `CADisplayLink` sleeps automatically when audio goes silent
- **~296 KB app bundle** — lightweight, instant launch, no Dock icon (`LSUIElement`)
- **No Screen Recording permission or virtual audio driver required** — uses the native macOS 15 `CATapDescription` global audio tap

<p align="center">
  <img src="docs/assets/03-performance-settings.png" alt="NotchWave Settings UI and performance metrics: 15 MB RAM, 0.0% idle CPU, 296 KB bundle, 0 dependencies" width="100%" />
</p>

---

## Features

### 5 Live Visualizer Styles
Powered by a real-time 512-point Hann-windowed `vDSP_fft_zrip` spectrum analyzer running at 30 Hz across 5 frequency bands (20 Hz – 14 kHz):

1. **Multicolor Ribbons** — layered, flowing multi-band spectrum ribbons
2. **Album-Tinted Ribbons** — automatically colored from the current track's artwork
3. **Equalizer Bars** — punchy, reactive vertical frequency bars
4. **Minimal Mono Wave** — clean single-line monochrome waveform
5. **CRT Oscilloscope** — full real-time time-domain waveform viewer with:
   - Rising-edge zero-crossing **trigger lock**
   - **CRT graticule** grid with center axis & ticks
   - **Phosphor persistence** trail & soft-clip limiting
   - Adjustable **timebase zoom** (`0.5× – 3.0×`)
   - 4 color presets: *Phosphor Green*, *Album Art Accent*, *Cyan CRT*, *Amber Scope*

<p align="center">
  <img src="docs/assets/02-visualizers-showcase.png" alt="NotchWave 5 real-time visualizer modes: CRT Oscilloscope, Multicolor Ribbons, Album-Tinted Ribbons, Equalizer Bars, Minimal Mono Wave" width="100%" />
</p>

### Seamless Hover Mini Player
- Anchors flush to your MacBook's physical notch (with a slim floating pill fallback on notchless external displays)
- Smooth, bouncy **60–120 Hz ProMotion damped-spring** expand/collapse animation
- Animated **dual-blob inner glow** extracted dynamically from the current album art (clipped cleanly inside the notch bezel)
- Controls for **Apple Music** and **Spotify** (Play/Pause, Previous, Next) via `DistributedNotificationCenter` (zero polling when idle)
- Clickable & **scrubbable progress bar** (progress polling runs only while expanded)

### Native Tabbed Settings UI
Open from the menu bar icon (`waveform`) or press **`⌘,`**:
- **Visualizer** — pick your style, tune sensitivity, wave speed, layer count, and glow intensity
- **Dimensions** — resize compact wing widths, compact height/width offsets, expanded width, and extra height
- **Oscilloscope** — choose phosphor color, timebase zoom, trigger lock, graticule grid, and persistence trail

---

## Quick Start

### Requirements
- **macOS 15.0 (Sequoia)** or later
- **Swift 6.2** (Xcode or Command Line Tools: `xcode-select --install`)
- Apple Silicon or Intel Mac (works best on notched MacBooks; falls back to a floating pill on notchless displays)

### Build & Run
```bash
git clone https://github.com/amizanramli/NotchWave.git
cd NotchWave

# Run unit tests
./scripts/run-tests.sh

# Build release app bundle (dist/NotchWave.app)
./scripts/build-app.sh

# Launch
open dist/NotchWave.app
```

To install permanently:
```bash
cp -R dist/NotchWave.app /Applications/
open /Applications/NotchWave.app
```

### Permissions
On first launch, macOS will prompt for:
1. **System Audio Recording** — lets NotchWave read live system audio *in memory only* to drive the visualizer. No audio is recorded, saved, or transmitted anywhere.
2. **Automation (Apple Music / Spotify)** — lets the mini player buttons send play/pause/skip commands.

If audio isn't reacting, click the NotchWave menu bar icon to check the tap status or jump straight to **System Settings → Privacy & Security → Screen & System Audio Recording**.

### Menu Bar Shortcuts
| Action | Shortcut |
| :--- | :--- |
| Open Settings | `⌘,` |
| Show / Hide NotchWave | `⌘H` |
| Launch at Login | Toggle in menu |
| Quit | `⌘Q` |

---

## Documentation

- [**Architecture & Performance**](docs/ARCHITECTURE.md) — Core Audio tap pipeline, FFT tuning, spring physics, and memory optimization notes
- [**Configuration Reference**](docs/CONFIGURATION.md) — every setting, default value, valid range, and `UserDefaults` key
- [**Contributing Guide**](CONTRIBUTING.md) — how to build, test, and submit pull requests

---

## Project Structure

```text
NotchWave/
├── Package.swift
├── Resources/Info.plist
├── scripts/
│   ├── build-app.sh       # Release build, .app bundle assembly & ad-hoc signing
│   └── run-tests.sh       # Standalone swiftc unit test harness
├── Sources/NotchWave/
│   ├── main.swift
│   ├── AppDelegate.swift
│   ├── Audio/
│   │   ├── AudioSpectrumEngine.swift
│   │   └── SpectrumAnalyzer.swift
│   ├── Media/
│   │   └── NowPlayingController.swift
│   ├── Models/
│   │   └── IslandSettings.swift
│   └── UI/
│       ├── MiniPlayerView.swift
│       ├── NotchGeometry.swift
│       ├── NotchPanelController.swift
│       ├── SettingsWindowController.swift
│       └── WaveformRibbonView.swift
├── Tests/NotchWaveTests/
│   └── NotchWaveTests.swift
└── docs/
    ├── ARCHITECTURE.md
    └── CONFIGURATION.md
```

---

## Contributing

Contributions are warmly welcomed! Whether it's a new visualizer style, better display edge-case handling, or another memory win:

1. **Fork** this repository
2. Create a feature branch (`git checkout -b feat/awesome-visualizer`)
3. Run `./scripts/run-tests.sh` and `./scripts/build-app.sh`
4. Open a **Pull Request**

See [CONTRIBUTING.md](CONTRIBUTING.md) for guidelines.

---

## Support the Project

If NotchWave earned a spot in your notch:
- **⭐ Star this repo** so more macOS enthusiasts can find it
- **🍴 Fork it** to experiment with your own visualizer styles and colors
- **🐛 Open an issue** if you spot a bug or have a feature idea

---

## License

Released under the [MIT License](LICENSE).
