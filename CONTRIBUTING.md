# Contributing to NotchWave

Thank you for helping make NotchWave even better!

## Principles

- **Zero external dependencies** — stick to Apple system frameworks (`AppKit`, `CoreAudio`, `AudioToolbox`, `Accelerate`, `QuartzCore`, `ServiceManagement`).
- **Keep RAM & CPU tiny** — avoid SwiftUI overhead, `CoreImage` filters, persistent caches, or background polling timers.
- **No media bloat** — please don't commit large videos, audio tracks, or compiled binaries (`dist/`, `.build/`).

## Local Workflow

1. **Fork** the repo and clone your fork.
2. Create a branch:
   ```bash
   git checkout -b feat/my-change
   ```
3. Make your edits under `Sources/NotchWave/`.
4. Run the test suite (works with Xcode Command Line Tools):
   ```bash
   ./scripts/run-tests.sh
   ```
5. Build and verify the release app bundle:
   ```bash
   ./scripts/build-app.sh
   open dist/NotchWave.app
   ```
6. Open a **Pull Request** describing what you changed and why.

## Reporting Bugs or Ideas

- Check existing issues first to avoid duplicates.
- For visual or notch-alignment bugs, include your **Mac model**, **macOS version**, and whether you use an **external monitor**.

If you find NotchWave useful, a **⭐ Star** or **🍴 Fork** means a lot!
