import AppKit
import QuartzCore

/// Multi-style, aggressive GPU-composited audio visualizer:
/// - Multicolor Ribbons (5 layered Siri/Apple Intelligence harmonic waves)
/// - Album-Tinted Ribbons (layered waves harmonized to current album art)
/// - Equalizer Bars (6 punchy rounded spectrum bars)
/// - Minimal Mono Wave (crisp white harmonic ribbon)
/// Stops its `CADisplayLink` completely when idle for ~0% CPU overhead.
final class WaveformRibbonView: NSView {
    private struct RibbonSpec {
        let bandIndex: Int
        let colors: [CGColor]
        let frequency: CGFloat
        let speed: CGFloat
        let phaseOffset: CGFloat
        let lineWidth: CGFloat
        let opacity: Float
        let amplitudeScale: CGFloat
        let verticalBias: CGFloat
    }

    private let multicolorSpecs: [RibbonSpec] = [
        RibbonSpec(
            bandIndex: 0,
            colors: [
                NSColor(srgbRed: 1.00, green: 0.14, blue: 0.36, alpha: 1.0).cgColor,
                NSColor(srgbRed: 0.78, green: 0.28, blue: 1.00, alpha: 1.0).cgColor
            ],
            frequency: 2.3, speed: 3.8, phaseOffset: 0.0,
            lineWidth: 3.0, opacity: 0.90, amplitudeScale: 1.08, verticalBias: 0.0
        ),
        RibbonSpec(
            bandIndex: 1,
            colors: [
                NSColor(srgbRed: 0.36, green: 0.34, blue: 1.00, alpha: 1.0).cgColor,
                NSColor(srgbRed: 0.04, green: 0.56, blue: 1.00, alpha: 1.0).cgColor
            ],
            frequency: 3.1, speed: 4.8, phaseOffset: 1.15,
            lineWidth: 2.5, opacity: 0.88, amplitudeScale: 1.02, verticalBias: 0.03
        ),
        RibbonSpec(
            bandIndex: 2,
            colors: [
                NSColor(srgbRed: 0.28, green: 0.88, blue: 1.00, alpha: 1.0).cgColor,
                NSColor(srgbRed: 0.16, green: 0.90, blue: 0.42, alpha: 1.0).cgColor
            ],
            frequency: 4.0, speed: 5.8, phaseOffset: 2.35,
            lineWidth: 2.1, opacity: 0.92, amplitudeScale: 0.96, verticalBias: -0.02
        ),
        RibbonSpec(
            bandIndex: 3,
            colors: [
                NSColor(srgbRed: 1.00, green: 0.86, blue: 0.04, alpha: 0.96).cgColor,
                NSColor(srgbRed: 1.00, green: 0.55, blue: 0.02, alpha: 0.96).cgColor
            ],
            frequency: 4.9, speed: 6.7, phaseOffset: 3.60,
            lineWidth: 1.7, opacity: 0.85, amplitudeScale: 0.90, verticalBias: 0.02
        ),
        RibbonSpec(
            bandIndex: 4,
            colors: [
                NSColor(srgbRed: 1.00, green: 1.00, blue: 1.00, alpha: 0.92).cgColor,
                NSColor(srgbRed: 0.78, green: 0.95, blue: 1.00, alpha: 0.88).cgColor
            ],
            frequency: 6.1, speed: 7.9, phaseOffset: 4.85,
            lineWidth: 1.3, opacity: 0.88, amplitudeScale: 0.82, verticalBias: 0.0
        )
    ]

    private var gradientLayers: [CAGradientLayer] = []
    private var shapeMasks: [CAShapeLayer] = []

    private var barGradientLayer = CAGradientLayer()
    private var barMaskLayer = CAShapeLayer()

    // Oscilloscope layers (CRT graticule grid, persistence trail, phosphor bloom, sharp core)
    private let scopeGridLayer = CAShapeLayer()
    private let scopeTrailLayer = CAShapeLayer()
    private let scopeGlowLayer = CAShapeLayer()
    private let scopeCoreLayer = CAShapeLayer()
    private var rawWaveformSamples: [Float] = []
    private var previousScopePath: CGPath?

    private var targetBands: [Float] = [0, 0, 0, 0, 0]
    private var displayBands: [Float] = [0, 0, 0, 0, 0]
    private var rmsEnergy: Float = 0
    private var phase: CGFloat = 0

    // Live-tunable parameters synced from IslandSettings
    var style: VisualizerStyle = .multicolorRibbons {
        didSet { updateLayerPaletteAndVisibility(); renderFrame() }
    }
    var sensitivity: CGFloat = 1.55
    var waveSpeed: CGFloat = 1.25
    var layerCount: Int = 5 {
        didSet { updateLayerPaletteAndVisibility(); renderFrame() }
    }
    var accentColor: NSColor = NSColor(srgbRed: 0.35, green: 0.75, blue: 1.0, alpha: 1.0) {
        didSet { updateLayerPaletteAndVisibility() }
    }
    var scopeColor: OscilloscopeColor = .phosphorGreen {
        didSet { updateLayerPaletteAndVisibility() }
    }
    var scopeTimebase: CGFloat = 1.0
    var scopeTriggerLock: Bool = true
    var scopeShowGrid: Bool = true {
        didSet { updateLayerPaletteAndVisibility(); updateScopeGridPath() }
    }
    var scopePersistence: Bool = true {
        didSet {
            scopeTrailLayer.isHidden = (style != .oscilloscope || !scopePersistence)
        }
    }

    nonisolated(unsafe) private var displayLink: CADisplayLink?
    private var isAnimating: Bool = false
    private let sampleSteps = 40

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        setupLayers()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        layer?.masksToBounds = false
        setupLayers()
    }

    deinit {
        displayLink?.invalidate()
        displayLink = nil
    }

    private func setupLayers() {
        guard let root = layer else { return }

        for spec in multicolorSpecs {
            let gradient = CAGradientLayer()
            gradient.colors = spec.colors
            gradient.startPoint = CGPoint(x: 0.0, y: 0.5)
            gradient.endPoint = CGPoint(x: 1.0, y: 0.5)
            gradient.opacity = spec.opacity

            let mask = CAShapeLayer()
            mask.fillColor = nil
            mask.strokeColor = NSColor.white.cgColor
            mask.lineWidth = spec.lineWidth
            mask.lineCap = .round
            mask.lineJoin = .round
            mask.actions = ["path": NSNull()]
            gradient.actions = ["bounds": NSNull(), "position": NSNull(), "colors": NSNull(), "hidden": NSNull()]

            gradient.mask = mask
            root.addSublayer(gradient)
            gradientLayers.append(gradient)
            shapeMasks.append(mask)
        }

        // Equalizer bars layer (6 rounded spectrum bars)
        barGradientLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
        barGradientLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        barGradientLayer.actions = ["bounds": NSNull(), "position": NSNull(), "colors": NSNull(), "hidden": NSNull()]
        barMaskLayer.fillColor = NSColor.white.cgColor
        barMaskLayer.actions = ["path": NSNull()]
        barGradientLayer.mask = barMaskLayer
        barGradientLayer.isHidden = true
        root.addSublayer(barGradientLayer)

        // Oscilloscope CRT graticule grid
        scopeGridLayer.fillColor = nil
        scopeGridLayer.strokeColor = NSColor(white: 1.0, alpha: 0.14).cgColor
        scopeGridLayer.lineWidth = 0.6
        scopeGridLayer.actions = ["path": NSNull(), "hidden": NSNull()]
        scopeGridLayer.isHidden = true
        root.addSublayer(scopeGridLayer)

        // Oscilloscope persistence ghost trail
        scopeTrailLayer.fillColor = nil
        scopeTrailLayer.lineWidth = 1.15
        scopeTrailLayer.lineCap = .round
        scopeTrailLayer.lineJoin = .round
        scopeTrailLayer.opacity = 0.28
        scopeTrailLayer.actions = ["path": NSNull(), "strokeColor": NSNull(), "hidden": NSNull()]
        scopeTrailLayer.isHidden = true
        root.addSublayer(scopeTrailLayer)

        // Oscilloscope soft phosphor glow halo
        scopeGlowLayer.fillColor = nil
        scopeGlowLayer.lineWidth = 3.4
        scopeGlowLayer.lineCap = .round
        scopeGlowLayer.lineJoin = .round
        scopeGlowLayer.opacity = 0.38
        scopeGlowLayer.actions = ["path": NSNull(), "strokeColor": NSNull(), "hidden": NSNull()]
        scopeGlowLayer.isHidden = true
        root.addSublayer(scopeGlowLayer)

        // Oscilloscope sharp beam core
        scopeCoreLayer.fillColor = nil
        scopeCoreLayer.lineWidth = 1.35
        scopeCoreLayer.lineCap = .round
        scopeCoreLayer.lineJoin = .round
        scopeCoreLayer.opacity = 0.98
        scopeCoreLayer.actions = ["path": NSNull(), "strokeColor": NSNull(), "hidden": NSNull()]
        scopeCoreLayer.isHidden = true
        root.addSublayer(scopeCoreLayer)

        updateLayerPaletteAndVisibility()
    }

    private func updateLayerPaletteAndVisibility() {
        let isBars = (style == .equalizerBars)
        let isScope = (style == .oscilloscope)
        barGradientLayer.isHidden = !isBars
        scopeGridLayer.isHidden = !isScope || !scopeShowGrid
        scopeTrailLayer.isHidden = !isScope || !scopePersistence
        scopeGlowLayer.isHidden = !isScope
        scopeCoreLayer.isHidden = !isScope

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if isScope {
            for g in gradientLayers { g.isHidden = true }
            let base = (scopeColor == .albumAccent) ? accentColor : scopeColor.nsColor
            let core = base.blended(withFraction: 0.45, of: .white) ?? base
            scopeTrailLayer.strokeColor = base.cgColor
            scopeGlowLayer.strokeColor = base.cgColor
            scopeCoreLayer.strokeColor = core.cgColor
            scopeGridLayer.strokeColor = base.withAlphaComponent(0.18).cgColor
        } else if isBars {
            for g in gradientLayers { g.isHidden = true }
            let lighter = accentColor.blended(withFraction: 0.35, of: .white) ?? accentColor
            barGradientLayer.colors = [
                NSColor(srgbRed: 1.0, green: 0.25, blue: 0.45, alpha: 1.0).cgColor,
                accentColor.cgColor,
                lighter.cgColor,
                NSColor(srgbRed: 0.25, green: 0.90, blue: 0.65, alpha: 1.0).cgColor
            ]
        } else {
            let maxVisible: Int
            switch style {
            case .minimalMonoWave:
                maxVisible = min(2, max(1, layerCount))
            default:
                maxVisible = max(1, min(multicolorSpecs.count, layerCount))
            }

            var hue: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0, alpha: CGFloat = 0
            accentColor.getHue(&hue, saturation: &sat, brightness: &bri, alpha: &alpha)

            for (i, g) in gradientLayers.enumerated() {
                g.isHidden = i >= maxVisible
                switch style {
                case .multicolorRibbons:
                    g.colors = multicolorSpecs[i].colors
                    g.opacity = multicolorSpecs[i].opacity
                case .albumTintedRibbons:
                    let shift = CGFloat(i - 2) * 0.065
                    let h1 = (hue + shift + 1.0).truncatingRemainder(dividingBy: 1.0)
                    let h2 = (hue + shift + 0.10 + 1.0).truncatingRemainder(dividingBy: 1.0)
                    let c1 = NSColor(hue: h1, saturation: min(1.0, sat * 1.1), brightness: min(1.0, 0.78 + CGFloat(i) * 0.05), alpha: 1.0)
                    let c2 = NSColor(hue: h2, saturation: max(0.35, sat - CGFloat(i) * 0.08), brightness: 1.0, alpha: 1.0)
                    g.colors = [c1.cgColor, c2.cgColor]
                    g.opacity = multicolorSpecs[i].opacity
                case .minimalMonoWave:
                    let alphaVal: CGFloat = (i == 0) ? 0.95 : 0.42
                    g.colors = [
                        NSColor(white: 1.0, alpha: alphaVal).cgColor,
                        NSColor(white: 0.86, alpha: alphaVal).cgColor
                    ]
                    g.opacity = (i == 0) ? 0.95 : 0.55
                case .equalizerBars, .oscilloscope:
                    break
                }
            }
        }

        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for gradient in gradientLayers {
            gradient.frame = bounds
        }
        barGradientLayer.frame = bounds
        scopeGridLayer.frame = bounds
        scopeTrailLayer.frame = bounds
        scopeGlowLayer.frame = bounds
        scopeCoreLayer.frame = bounds
        updateScopeGridPath()
        CATransaction.commit()
        renderFrame()
    }

    func applySettings(_ settings: IslandSettings) {
        self.sensitivity = settings.sensitivity
        self.waveSpeed = settings.waveSpeed
        self.layerCount = settings.layerCount
        self.scopeColor = settings.scopeColor
        self.scopeTimebase = settings.scopeTimebase
        self.scopeTriggerLock = settings.scopeTriggerLock
        self.scopeShowGrid = settings.scopeShowGrid
        self.scopePersistence = settings.scopePersistence
        self.style = settings.visualizerStyle
    }

    func updateWaveform(samples: [Float]) {
        self.rawWaveformSamples = samples
        if style == .oscilloscope && !samples.isEmpty {
            startAnimating()
        }
    }

    func updateSpectrum(bands: [Float], rms: Float, active: Bool) {
        for i in 0..<min(5, bands.count) {
            targetBands[i] = bands[i]
        }
        rmsEnergy = rms

        if active {
            startAnimating()
        } else if !hasVisibleEnergy() {
            stopAnimating()
            renderFrame()
        }
    }

    func startAnimating() {
        guard !isAnimating else { return }
        isAnimating = true
        let link = displayLink(target: self, selector: #selector(handleDisplayLink(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    func stopAnimating() {
        isAnimating = false
        displayLink?.invalidate()
        displayLink = nil
    }

    private func hasVisibleEnergy() -> Bool {
        displayBands.contains(where: { $0 > 0.01 })
    }

    @objc private func handleDisplayLink(_ sender: CADisplayLink) {
        let dt = CGFloat(min(0.05, max(0.004, sender.targetTimestamp - sender.timestamp)))
        let bassKick = CGFloat(displayBands[0]) * 1.15
        let energyBoost = 1.0 + CGFloat(min(2.6, rmsEnergy * 7.5)) + bassKick
        phase += dt * energyBoost * waveSpeed

        for i in 0..<5 {
            let target = targetBands[i]
            // Aggressive fast attack, punchy decay.
            let rate: Float = target > displayBands[i] ? 0.56 : 0.21
            displayBands[i] += (target - displayBands[i]) * rate
            if displayBands[i] < 0.003 {
                displayBands[i] = 0
            }
        }

        renderFrame()

        if !hasVisibleEnergy() && targetBands.allSatisfy({ $0 <= 0.005 }) {
            stopAnimating()
        }
    }

    private func renderFrame() {
        let w = bounds.width
        let h = bounds.height
        guard w > 4, h > 4 else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if style == .equalizerBars {
            renderBars(width: w, height: h)
        } else if style == .oscilloscope {
            renderOscilloscope(width: w, height: h)
        } else {
            renderRibbons(width: w, height: h)
        }

        CATransaction.commit()
    }

    private func updateScopeGridPath() {
        let w = bounds.width
        let h = bounds.height
        guard w > 6, h > 6 else { return }

        let grid = CGMutablePath()
        // Center horizontal axis
        let midY = h * 0.5
        grid.move(to: CGPoint(x: 0, y: midY))
        grid.addLine(to: CGPoint(x: w, y: midY))

        // Vertical graticule divisions (4 segments)
        let divisions = 4
        for i in 1..<divisions {
            let x = w * CGFloat(i) / CGFloat(divisions)
            grid.move(to: CGPoint(x: x, y: 1))
            grid.addLine(to: CGPoint(x: x, y: h - 1))
        }

        // Small center crosshair ticks along horizontal axis
        let tickCount = 8
        for i in 1..<tickCount {
            let x = w * CGFloat(i) / CGFloat(tickCount)
            grid.move(to: CGPoint(x: x, y: midY - 1.5))
            grid.addLine(to: CGPoint(x: x, y: midY + 1.5))
        }

        scopeGridLayer.path = grid
    }

    private func renderOscilloscope(width w: CGFloat, height h: CGFloat) {
        let midY = h * 0.5
        let maxAmp = h * 0.44
        let path = CGMutablePath()

        guard rawWaveformSamples.count >= 8 else {
            path.move(to: CGPoint(x: 0, y: midY))
            path.addLine(to: CGPoint(x: w, y: midY))
            scopeGlowLayer.path = path
            scopeCoreLayer.path = path
            return
        }

        let totalCount = rawWaveformSamples.count
        // Timebase controls how many samples span the scope width (0.5x zoomed in, 3.0x wide window).
        let windowSamples = max(24, min(totalCount, Int(CGFloat(totalCount) / max(0.5, min(3.0, scopeTimebase)))))

        // Rising-edge zero-crossing trigger lock stabilizes the waveform trace.
        var startIndex = 0
        if scopeTriggerLock {
            let searchLimit = max(1, totalCount - windowSamples)
            for i in 1..<searchLimit {
                if rawWaveformSamples[i - 1] <= 0 && rawWaveformSamples[i] > 0 {
                    startIndex = i
                    break
                }
            }
        }

        let pointSteps = min(96, windowSamples)
        let gain = max(1.2, sensitivity * 2.2)

        for step in 0..<pointSteps {
            let nx = CGFloat(step) / CGFloat(max(1, pointSteps - 1))
            let samplePos = startIndex + Int(nx * CGFloat(windowSamples - 1))
            let clampedIdx = max(0, min(totalCount - 1, samplePos))
            let sample = CGFloat(rawWaveformSamples[clampedIdx]) * gain
            // Soft tanh-like clip so aggressive peaks stay clean inside the CRT frame.
            let shaped = sample / (1.0 + abs(sample) * 0.65)
            let y = max(1.0, min(h - 1.0, midY + shaped * maxAmp))
            let x = nx * w

            if step == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }

        if scopePersistence {
            scopeTrailLayer.path = previousScopePath ?? path
        }
        previousScopePath = path
        scopeGlowLayer.path = path
        scopeCoreLayer.path = path
    }

    private func renderBars(width w: CGFloat, height h: CGFloat) {
        let barCount = 6
        let gap: CGFloat = max(2, min(4, w * 0.06))
        let barW = max(2, (w - gap * CGFloat(barCount - 1)) / CGFloat(barCount))
        let path = CGMutablePath()

        let mappedLevels: [Float] = [
            displayBands[0],
            (displayBands[0] * 0.4 + displayBands[1] * 0.6),
            displayBands[1],
            displayBands[2],
            displayBands[3],
            displayBands[4]
        ]

        for i in 0..<barCount {
            let boosted = min(1.0, CGFloat(mappedLevels[i]) * sensitivity * 0.92)
            let barH = max(2.5, boosted * (h - 2))
            let x = CGFloat(i) * (barW + gap)
            let y = (h - barH) / 2.0
            let radius = min(barW / 2.0, barH / 2.0)
            path.addRoundedRect(in: CGRect(x: x, y: y, width: barW, height: barH), cornerWidth: radius, cornerHeight: radius)
        }
        barMaskLayer.path = path
    }

    private func renderRibbons(width w: CGFloat, height h: CGFloat) {
        let midY = h * 0.5
        let maxAmp = h * 0.48
        let kickBoost = 1.0 + CGFloat(displayBands[0]) * 0.35

        for (index, spec) in multicolorSpecs.enumerated() where !gradientLayers[index].isHidden {
            let path = CGMutablePath()
            let level = min(1.35, CGFloat(displayBands[spec.bandIndex]) * sensitivity)
            let amp = max(0.65, min(maxAmp, level * maxAmp * spec.amplitudeScale * kickBoost))
            let baseline = midY + h * spec.verticalBias

            for step in 0...sampleSteps {
                let nx = CGFloat(step) / CGFloat(sampleSteps)
                let x = nx * w
                let env = sin(nx * .pi)
                let envSmooth = env * env * 0.25 + env * 0.75

                let theta = nx * spec.frequency * .pi * 2.0 - phase * spec.speed + spec.phaseOffset
                let secondary = sin(theta * 1.85 + spec.phaseOffset * 0.85) * 0.30
                let tertiary = cos(theta * 2.6 - phase * 1.4) * 0.14
                let rawY = (sin(theta) + secondary + tertiary) * 0.82
                let y = max(1.0, min(h - 1.0, baseline + rawY * amp * envSmooth))

                if step == 0 {
                    path.move(to: CGPoint(x: x, y: y))
                } else {
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            }

            shapeMasks[index].path = path
        }
    }
}
