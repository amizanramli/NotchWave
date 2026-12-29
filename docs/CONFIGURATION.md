# Configuration Reference

All settings are saved automatically in `UserDefaults.standard` and can be adjusted live from **Settings** (`⌘,`). You can restore defaults at any time from the Settings window.

## Visualizer Tab

| Setting | `UserDefaults` Key | Default | Notes |
| :--- | :--- | :--- | :--- |
| Visualizer Style | `nw_visualizerStyle` | `Multicolor Ribbons` | Options: `Multicolor Ribbons`, `Album-Tinted Ribbons`, `Equalizer Bars`, `Minimal Mono Wave`, `Oscilloscope` |
| Sensitivity | `nw_sensitivity` | `1.55` | Multiplier for visualizer amplitude response |
| Wave Speed | `nw_waveSpeed` | `1.25` | Controls phase/scroll speed of wave styles |
| Layer Count | `nw_layerCount` | `5` | Clamped to `2...5` layers |
| Glow Intensity | `nw_glowIntensity` | `0.72` | Strength of the animated inner album-art glow when expanded |

## Dimensions Tab

| Setting | `UserDefaults` Key | Default | Notes |
| :--- | :--- | :--- | :--- |
| Left Wing Width | `nw_leftWingWidth` | `32` pt | Width of the compact left wing beside the notch |
| Right Wing Width | `nw_rightWingWidth` | `52` pt | Width of the compact right wing (hosts the live visualizer) |
| Compact Base Width Offset | `nw_compactBaseWidthOffset` | `0` pt | Fine-tune compact width relative to hardware notch width |
| Compact Height Offset | `nw_compactHeightOffset` | `0` pt | Fine-tune compact height relative to hardware notch height |
| Expanded Width | `nw_expandedWidth` | `292` pt | Total width of the expanded mini player |
| Expanded Extra Height | `nw_expandedExtraHeight` | `68` pt | Additional height added below the notch when expanded |

## Oscilloscope Tab

| Setting | `UserDefaults` Key | Default | Notes |
| :--- | :--- | :--- | :--- |
| Phosphor Color | `nw_scopeColor` | `Phosphor Green` | Options: `Phosphor Green`, `Album Art Accent`, `Cyan CRT`, `Amber Scope` |
| Timebase Zoom | `nw_scopeTimebase` | `1.0` | Horizontal zoom (`0.5× – 3.0×`) |
| Trigger Lock | `nw_scopeTriggerLock` | `true` | Locks trace to rising-edge zero-crossings for a stable waveform |
| CRT Graticule Grid | `nw_scopeShowGrid` | `true` | Shows center axis, vertical divisions, and center ticks |
| Phosphor Persistence | `nw_scopePersistence` | `true` | Renders a faint trailing ghost trace behind the active beam |

## Resetting via Terminal

To reset all NotchWave preferences manually:

```bash
defaults delete com.local.notchwave
```

## Privacy Permissions

NotchWave requires:

- **System Audio Recording** (`NSAudioCaptureUsageDescription`) — read-only in-memory tap to drive live audio visuals.
- **Automation** (`NSAppleEventsUsageDescription`) — controls Apple Music and Spotify playback from the expanded mini player.

Open System Settings directly if you need to re-enable audio access:

```bash
open "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture"
```
