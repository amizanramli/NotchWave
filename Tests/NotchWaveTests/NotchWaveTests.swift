import Foundation
import XCTest
@testable import NotchWave

final class SpectrumAnalyzerTests: XCTestCase {
    func testSilenceRemainsInactive() {
        let analyzer = SpectrumAnalyzer(silenceThreshold: 0.0025, silenceHoldSeconds: 1.5)
        let silent = [Float](repeating: 0, count: SpectrumAnalyzer.fftSize)
        let bands = analyzer.analyze(samples: silent, sampleRate: 48_000, deltaTime: 0.033)

        XCTAssertEqual(bands.count, SpectrumAnalyzer.bandCount)
        XCTAssertTrue(bands.allSatisfy { $0 == 0 })
        XCTAssertFalse(analyzer.isActive)
    }

    func testLowFrequencyEnergizesBass() {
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

        XCTAssertTrue(analyzer.isActive)
        XCTAssertGreaterThan(bands[0], bands[4])
        XCTAssertGreaterThan(bands[0], 0.3)
    }

    func testSilenceHysteresis() {
        let analyzer = SpectrumAnalyzer(silenceThreshold: 0.0025, silenceHoldSeconds: 1.0)
        let tone = (0..<SpectrumAnalyzer.fftSize).map { i -> Float in
            Float(sin(2.0 * Double.pi * 440.0 * Double(i) / 48_000.0)) * 0.5
        }
        let silent = [Float](repeating: 0, count: SpectrumAnalyzer.fftSize)

        analyzer.analyze(samples: tone, sampleRate: 48_000, deltaTime: 0.033)
        XCTAssertTrue(analyzer.isActive)

        analyzer.analyze(samples: silent, sampleRate: 48_000, deltaTime: 0.5)
        XCTAssertTrue(analyzer.isActive)

        analyzer.analyze(samples: silent, sampleRate: 48_000, deltaTime: 0.6)
        XCTAssertFalse(analyzer.isActive)
    }
}

final class NotchMetricsTests: XCTestCase {
    func testAnchoredFlushToNotch() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let metrics = NotchMetrics(
            screenFrame: screen,
            hasPhysicalNotch: true,
            notchWidth: 184,
            notchHeight: 37,
            topInset: 0
        )

        let frame = metrics.centeredPanelFrame(width: 290, height: 37)
        XCTAssertEqual(frame.midX, screen.midX)
        XCTAssertEqual(frame.maxY, screen.maxY)
        XCTAssertEqual(frame.width, 290)
        XCTAssertEqual(frame.height, 37)
    }

    func testNotchlessFloatingPill() {
        let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let metrics = NotchMetrics(
            screenFrame: screen,
            hasPhysicalNotch: false,
            notchWidth: 0,
            notchHeight: 30,
            topInset: 6
        )

        let frame = metrics.centeredPanelFrame(width: 146, height: 30)
        XCTAssertEqual(frame.midX, screen.midX)
        XCTAssertEqual(frame.maxY, screen.maxY - 6)
    }
}
