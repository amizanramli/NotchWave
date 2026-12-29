# Architecture & Performance

NotchWave is designed around two goals: **zero-lag visual responsiveness** and an **extremely small memory footprint**.

## High-Level Data Flow

```text
System Audio Output
   │
   ▼
CATapDescription (stereoGlobalTapButExcludeProcesses: [])
   │  (zero-allocation 2048-float ring buffer)
   ▼
AudioSpectrumEngine (30 Hz timer)
   ├──► SpectrumAnalyzer (512-pt Hann FFT via Accelerate vDSP)
   │       └── 5 frequency bands (20–95, 95–280, 280–1100, 1100–4200, 4200–14000 Hz)
   │           attackRate = 0.64, decayRate = 0.22, adaptive peak follower, 1.5s silence hold
   └──► Raw waveform slice (gated by OSAllocatedUnfairLock; emitted only in Oscilloscope mode)
           │
           ▼
WaveformRibbonView (single shared instance)
   ├── Compact right wing (idle/closed)
   └── Expanded MiniPlayerView slot (morphs seamlessly on hover)
```

## Components

| File | Responsibility |
| :--- | :--- |
| `Audio/AudioSpectrumEngine.swift` | Creates the macOS 15 global stereo tap and private aggregate device, copies audio into a lock-protected ring buffer with zero heap allocations on the audio callback thread, and runs analysis at 30 Hz. |
| `Audio/SpectrumAnalyzer.swift` | Executes a 512-point real FFT (`vDSP_fft_zrip`) with a Hann window, applies band aggregation, exponential attack/decay smoothing, adaptive peak tracking, and silence hysteresis so the visualizer sleeps cleanly. |
| `Media/NowPlayingController.swift` | Subscribes to `DistributedNotificationCenter` updates from Apple Music and Spotify (zero idle polling). Runs `osascript` asynchronously for transport commands, polls playback progress **only while expanded**, and fetches Spotify artwork with an ephemeral zero-cache `URLSession` downsampled to 96×96. |
| `Models/IslandSettings.swift` | Persists all preferences in `UserDefaults` and provides `DominantColorExtractor` (a fast 16×16 vibrant color scanner for album art glow). |
| `UI/NotchGeometry.swift` | Computes exact hardware notch placement using `NSScreen.safeAreaInsets.top`, `auxiliaryTopLeftArea`, and `auxiliaryTopRightArea`. Falls back to a slim centered pill on notchless displays. |
| `UI/NotchPanelController.swift` | Hosts a fixed transparent `NSPanel` above the menu bar (`.statusBar + 1`) with `hitTest` pass-through outside the bezel. Drives expand/compact/hide transitions using a 60–120 Hz ProMotion damped-spring `CADisplayLink` and renders two drifting, beat-reactive radial gradient glow blobs clipped **inside** the bezel. |
| `UI/WaveformRibbonView.swift` | Renders all 5 visualizer styles in a single shared view instance so no duplicate canvas or display link is ever created. Stops its `CADisplayLink` whenever audio is silent. |
| `UI/MiniPlayerView.swift` | Frame-based mini player with album art, track metadata, SF Symbol transport controls, and a clickable/scrubbable `ProgressBarView`. |
| `UI/SettingsWindowController.swift` | Native tabbed AppKit preferences window (Visualizer, Dimensions, Oscilloscope). Uses `isReleasedWhenClosed = true` so its memory is freed immediately on close. |

## Memory Optimization Notes

Key decisions that reduced the physical footprint from **39 MB → ~15 MB**:

1. **No SwiftUI or WebView** — pure AppKit + QuartzCore.
2. **No `CoreImage` / `CIScreenBlendMode`** — replaced with lightweight Core Graphics drawing.
3. **Single shared `WaveformRibbonView`** — smoothly reparented/morphed between compact and expanded states rather than running two live visualizer views.
4. **Gated waveform copies** — `rawSlice` waveform arrays are only copied when the active style is `Oscilloscope`.
5. **Ephemeral artwork fetching** — zero-cache `URLSession` invalidated immediately after each Spotify artwork download, plus 96×96 downsampling.
6. **Release-on-close Settings window** — preferences window allocates only while open.
7. **Idle display-link sleep** — `CADisplayLink` pauses when audio falls silent, yielding **0.0% idle CPU**.
