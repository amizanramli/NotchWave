import AppKit
import Foundation

enum VisualizerStyle: String, CaseIterable, Sendable {
    case multicolorRibbons = "Multicolor Ribbons"
    case albumTintedRibbons = "Album-Tinted Ribbons"
    case equalizerBars = "Equalizer Bars"
    case minimalMonoWave = "Minimal Mono Wave"
    case oscilloscope = "Oscilloscope"
}

enum OscilloscopeColor: String, CaseIterable, Sendable {
    case phosphorGreen = "Phosphor Green"
    case albumAccent = "Album Art Accent"
    case cyanCRT = "Cyan CRT"
    case amberScope = "Amber Scope"

    var nsColor: NSColor {
        switch self {
        case .phosphorGreen: return NSColor(srgbRed: 0.20, green: 1.00, blue: 0.48, alpha: 1.0)
        case .albumAccent:   return NSColor(srgbRed: 0.35, green: 0.78, blue: 1.00, alpha: 1.0)
        case .cyanCRT:       return NSColor(srgbRed: 0.18, green: 0.96, blue: 1.00, alpha: 1.0)
        case .amberScope:    return NSColor(srgbRed: 1.00, green: 0.69, blue: 0.12, alpha: 1.0)
        }
    }
}

/// Persisted user preferences for sizing, visualizer style, aggressiveness, and ambient glow.
@MainActor
final class IslandSettings {
    static let shared = IslandSettings()

    private let defaults = UserDefaults.standard
    private enum Key {
        static let visualizerStyle = "nw_visualizerStyle"
        static let leftWingWidth = "nw_leftWingWidth"
        static let rightWingWidth = "nw_rightWingWidth"
        static let compactBaseWidthOffset = "nw_compactBaseWidthOffset"
        static let compactHeightOffset = "nw_compactHeightOffset"
        static let expandedWidth = "nw_expandedWidth"
        static let expandedExtraHeight = "nw_expandedExtraHeight"
        static let sensitivity = "nw_sensitivity"
        static let waveSpeed = "nw_waveSpeed"
        static let layerCount = "nw_layerCount"
        static let glowIntensity = "nw_glowIntensity"
        static let scopeColor = "nw_scopeColor"
        static let scopeTimebase = "nw_scopeTimebase"
        static let scopeTriggerLock = "nw_scopeTriggerLock"
        static let scopeShowGrid = "nw_scopeShowGrid"
        static let scopePersistence = "nw_scopePersistence"
    }

    var onChange: (() -> Void)?

    var visualizerStyle: VisualizerStyle {
        didSet { defaults.set(visualizerStyle.rawValue, forKey: Key.visualizerStyle); onChange?() }
    }
    var leftWingWidth: CGFloat {
        didSet { defaults.set(Double(leftWingWidth), forKey: Key.leftWingWidth); onChange?() }
    }
    var rightWingWidth: CGFloat {
        didSet { defaults.set(Double(rightWingWidth), forKey: Key.rightWingWidth); onChange?() }
    }
    var compactBaseWidthOffset: CGFloat {
        didSet { defaults.set(Double(compactBaseWidthOffset), forKey: Key.compactBaseWidthOffset); onChange?() }
    }
    var compactHeightOffset: CGFloat {
        didSet { defaults.set(Double(compactHeightOffset), forKey: Key.compactHeightOffset); onChange?() }
    }
    var expandedWidth: CGFloat {
        didSet { defaults.set(Double(expandedWidth), forKey: Key.expandedWidth); onChange?() }
    }
    var expandedExtraHeight: CGFloat {
        didSet { defaults.set(Double(expandedExtraHeight), forKey: Key.expandedExtraHeight); onChange?() }
    }
    var sensitivity: CGFloat {
        didSet { defaults.set(Double(sensitivity), forKey: Key.sensitivity); onChange?() }
    }
    var waveSpeed: CGFloat {
        didSet { defaults.set(Double(waveSpeed), forKey: Key.waveSpeed); onChange?() }
    }
    var layerCount: Int {
        didSet { defaults.set(layerCount, forKey: Key.layerCount); onChange?() }
    }
    var glowIntensity: CGFloat {
        didSet { defaults.set(Double(glowIntensity), forKey: Key.glowIntensity); onChange?() }
    }
    var scopeColor: OscilloscopeColor {
        didSet { defaults.set(scopeColor.rawValue, forKey: Key.scopeColor); onChange?() }
    }
    var scopeTimebase: CGFloat {
        didSet { defaults.set(Double(scopeTimebase), forKey: Key.scopeTimebase); onChange?() }
    }
    var scopeTriggerLock: Bool {
        didSet { defaults.set(scopeTriggerLock, forKey: Key.scopeTriggerLock); onChange?() }
    }
    var scopeShowGrid: Bool {
        didSet { defaults.set(scopeShowGrid, forKey: Key.scopeShowGrid); onChange?() }
    }
    var scopePersistence: Bool {
        didSet { defaults.set(scopePersistence, forKey: Key.scopePersistence); onChange?() }
    }

    private init() {
        let styleRaw = defaults.string(forKey: Key.visualizerStyle) ?? VisualizerStyle.multicolorRibbons.rawValue
        self.visualizerStyle = VisualizerStyle(rawValue: styleRaw) ?? .multicolorRibbons
        self.leftWingWidth = defaults.object(forKey: Key.leftWingWidth) != nil ? CGFloat(defaults.double(forKey: Key.leftWingWidth)) : 32
        self.rightWingWidth = defaults.object(forKey: Key.rightWingWidth) != nil ? CGFloat(defaults.double(forKey: Key.rightWingWidth)) : 52
        self.compactBaseWidthOffset = defaults.object(forKey: Key.compactBaseWidthOffset) != nil ? CGFloat(defaults.double(forKey: Key.compactBaseWidthOffset)) : 0
        self.compactHeightOffset = defaults.object(forKey: Key.compactHeightOffset) != nil ? CGFloat(defaults.double(forKey: Key.compactHeightOffset)) : 0
        self.expandedWidth = defaults.object(forKey: Key.expandedWidth) != nil ? CGFloat(defaults.double(forKey: Key.expandedWidth)) : 292
        self.expandedExtraHeight = defaults.object(forKey: Key.expandedExtraHeight) != nil ? CGFloat(defaults.double(forKey: Key.expandedExtraHeight)) : 68
        self.sensitivity = defaults.object(forKey: Key.sensitivity) != nil ? CGFloat(defaults.double(forKey: Key.sensitivity)) : 1.55
        self.waveSpeed = defaults.object(forKey: Key.waveSpeed) != nil ? CGFloat(defaults.double(forKey: Key.waveSpeed)) : 1.25
        self.layerCount = defaults.object(forKey: Key.layerCount) != nil ? max(2, min(5, defaults.integer(forKey: Key.layerCount))) : 5
        self.glowIntensity = defaults.object(forKey: Key.glowIntensity) != nil ? CGFloat(defaults.double(forKey: Key.glowIntensity)) : 0.72
        let scopeRaw = defaults.string(forKey: Key.scopeColor) ?? OscilloscopeColor.phosphorGreen.rawValue
        self.scopeColor = OscilloscopeColor(rawValue: scopeRaw) ?? .phosphorGreen
        self.scopeTimebase = defaults.object(forKey: Key.scopeTimebase) != nil ? CGFloat(defaults.double(forKey: Key.scopeTimebase)) : 1.0
        self.scopeTriggerLock = defaults.object(forKey: Key.scopeTriggerLock) != nil ? defaults.bool(forKey: Key.scopeTriggerLock) : true
        self.scopeShowGrid = defaults.object(forKey: Key.scopeShowGrid) != nil ? defaults.bool(forKey: Key.scopeShowGrid) : true
        self.scopePersistence = defaults.object(forKey: Key.scopePersistence) != nil ? defaults.bool(forKey: Key.scopePersistence) : true
    }

    func resetToDefaults() {
        visualizerStyle = .multicolorRibbons
        leftWingWidth = 32
        rightWingWidth = 52
        compactBaseWidthOffset = 0
        compactHeightOffset = 0
        expandedWidth = 292
        expandedExtraHeight = 68
        sensitivity = 1.55
        waveSpeed = 1.25
        layerCount = 5
        glowIntensity = 0.72
        scopeColor = .phosphorGreen
        scopeTimebase = 1.0
        scopeTriggerLock = true
        scopeShowGrid = true
        scopePersistence = true
    }
}

/// Fast, zero-dependency dominant vibrant color extractor for downsampled album art.
enum DominantColorExtractor {
    static func extractVibrantColor(from image: NSImage) -> NSColor? {
        let sampleSize = 16
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: sampleSize,
            pixelsHigh: sampleSize,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: sampleSize * 4,
            bitsPerPixel: 32
        ) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(
            in: NSRect(x: 0, y: 0, width: sampleSize, height: sampleSize),
            from: NSRect(origin: .zero, size: image.size),
            operation: .copy,
            fraction: 1.0
        )
        NSGraphicsContext.restoreGraphicsState()

        guard let data = bitmap.bitmapData else { return nil }

        var weightedR: Double = 0
        var weightedG: Double = 0
        var weightedB: Double = 0
        var totalWeight: Double = 0

        for i in 0..<(sampleSize * sampleSize) {
            let offset = i * 4
            let r = Double(data[offset]) / 255.0
            let g = Double(data[offset + 1]) / 255.0
            let b = Double(data[offset + 2]) / 255.0
            let a = Double(data[offset + 3]) / 255.0
            guard a > 0.5 else { continue }

            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            let sat = maxC > 0 ? (maxC - minC) / maxC : 0
            // Skip near-black and near-white pixels so the glow feels vibrant & rich.
            if maxC < 0.14 || (maxC > 0.92 && sat < 0.12) { continue }

            let weight = 0.25 + sat * sat * 2.2
            weightedR += r * weight
            weightedG += g * weight
            weightedB += b * weight
            totalWeight += weight
        }

        guard totalWeight > 0.01 else { return nil }

        let avgR = CGFloat(weightedR / totalWeight)
        let avgG = CGFloat(weightedG / totalWeight)
        let avgB = CGFloat(weightedB / totalWeight)

        var hue: CGFloat = 0
        var sat: CGFloat = 0
        var bri: CGFloat = 0
        var alpha: CGFloat = 0
        NSColor(srgbRed: avgR, green: avgG, blue: avgB, alpha: 1.0)
            .getHue(&hue, saturation: &sat, brightness: &bri, alpha: &alpha)

        return NSColor(
            hue: hue,
            saturation: min(1.0, max(0.55, sat * 1.25)),
            brightness: min(1.0, max(0.75, bri * 1.15)),
            alpha: 1.0
        )
    }
}
