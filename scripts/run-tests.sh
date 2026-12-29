#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
TMP_BIN="$(mktemp -t notchwave_tests)"
TMP_MAIN="$(mktemp -t notchwave_tests_main).swift"
trap 'rm -f "${TMP_BIN}" "${TMP_MAIN}"' EXIT

cat > "${TMP_MAIN}" <<'EOF'
import Foundation
import CoreGraphics

@main
struct TestRunner {
    static func main() {
        var passed = 0
        var failed = 0

        func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
            if condition() {
                passed += 1
                print("  ✓ \(message)")
            } else {
                failed += 1
                print("  ✗ FAIL: \(message)")
            }
        }

        print("Running NotchWave unit tests (Command Line Tools harness)...")

// Test 1: Silence remains inactive and outputs zero energy
do {
    let analyzer = SpectrumAnalyzer(silenceThreshold: 0.0025, silenceHoldSeconds: 1.5)
    let silent = [Float](repeating: 0, count: SpectrumAnalyzer.fftSize)
    let bands = analyzer.analyze(samples: silent, sampleRate: 48_000, deltaTime: 0.033)
    expect(bands.count == SpectrumAnalyzer.bandCount, "SpectrumAnalyzer returns 5 bands")
    expect(bands.allSatisfy { $0 == 0 }, "Silence produces zero band energy")
    expect(!analyzer.isActive, "Silence keeps isActive false")
}

// Test 2: Low-frequency sine wave energizes bass band above treble
do {
    let analyzer = SpectrumAnalyzer()
    let sampleRate = 48_000.0
    let freq = 60.0
    let samples = (0..<SpectrumAnalyzer.fftSize).map { i -> Float in
        Float(sin(2.0 * Double.pi * freq * Double(i) / sampleRate)) * 0.6
    }
    var bands = [Float]()
    for _ in 0..<8 {
        bands = analyzer.analyze(samples: samples, sampleRate: sampleRate, deltaTime: 0.033)
    }
    expect(analyzer.isActive, "60 Hz sine activates analyzer")
    expect(bands[0] > bands[4], "Bass band exceeds treble band (\(bands[0]) > \(bands[4]))")
    expect(bands[0] > 0.3, "Bass band energy is substantial (\(bands[0]))")
}

// Test 3: Silence hysteresis
do {
    let analyzer = SpectrumAnalyzer(silenceThreshold: 0.0025, silenceHoldSeconds: 1.0)
    let tone = (0..<SpectrumAnalyzer.fftSize).map { i -> Float in
        Float(sin(2.0 * Double.pi * 440.0 * Double(i) / 48_000.0)) * 0.5
    }
    let silent = [Float](repeating: 0, count: SpectrumAnalyzer.fftSize)
    analyzer.analyze(samples: tone, sampleRate: 48_000, deltaTime: 0.033)
    expect(analyzer.isActive, "Tone activates analyzer")
    analyzer.analyze(samples: silent, sampleRate: 48_000, deltaTime: 0.5)
    expect(analyzer.isActive, "Stays active during 0.5s silence (< 1.0s hold)")
    analyzer.analyze(samples: silent, sampleRate: 48_000, deltaTime: 0.6)
    expect(!analyzer.isActive, "Deactivates after 1.1s silence (> 1.0s hold)")
}

// Test 4: Notch geometry anchors flush to physical notch
do {
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let metrics = NotchMetrics(
        screenFrame: screen,
        hasPhysicalNotch: true,
        notchWidth: 184,
        notchHeight: 37,
        topInset: 0
    )
    let frame = metrics.centeredPanelFrame(width: 290, height: 37)
    expect(frame.midX == screen.midX, "Physical notch panel horizontally centered")
    expect(frame.maxY == screen.maxY, "Physical notch panel flush to top edge")
}

// Test 5: Notchless external display fallback pill
do {
    let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    let metrics = NotchMetrics(
        screenFrame: screen,
        hasPhysicalNotch: false,
        notchWidth: 0,
        notchHeight: 30,
        topInset: 6
    )
    let frame = metrics.centeredPanelFrame(width: 146, height: 30)
    expect(frame.midX == screen.midX, "Notchless pill horizontally centered")
    expect(frame.maxY == screen.maxY - 6, "Notchless pill applies top inset")
}

        print("Summary: \(passed) passed, \(failed) failed")
        if failed > 0 { exit(1) }
    }
}
EOF

swiftc \
    -framework AppKit -framework Accelerate \
    "${PROJECT_DIR}/Sources/NotchWave/Audio/SpectrumAnalyzer.swift" \
    "${PROJECT_DIR}/Sources/NotchWave/UI/NotchGeometry.swift" \
    "${TMP_MAIN}" \
    -o "${TMP_BIN}"

"${TMP_BIN}"
