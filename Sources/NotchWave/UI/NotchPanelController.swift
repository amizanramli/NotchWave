import AppKit
import QuartzCore

/// Hover-tracking root view holding the black notch bezel.
/// Keeps a fixed transparent canvas so `bezelView` animates at full 60/120 Hz GPU smoothness
/// with zero WindowServer frame-resize stutter, while passing clicks outside the bezel right through.
private final class IslandContainerView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    private var trackingArea: NSTrackingArea?

    let bezelView = NSView()
    /// Living, animated ambient album-art glow strictly clipped *inside* `bezelView`.
    let primaryGlowLayer = CAGradientLayer()
    let secondaryGlowLayer = CAGradientLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        bezelView.wantsLayer = true
        bezelView.layer?.backgroundColor = NSColor.black.cgColor
        bezelView.layer?.cornerCurve = .continuous
        bezelView.layer?.cornerRadius = 14
        bezelView.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        bezelView.layer?.masksToBounds = true
        bezelView.layer?.actions = ["cornerRadius": NSNull(), "bounds": NSNull(), "position": NSNull()]
        addSubview(bezelView)

        // Two radial gradient blobs clipped inside the black bezel for a lush, living inner aura.
        for glow in [primaryGlowLayer, secondaryGlowLayer] {
            glow.type = .radial
            glow.startPoint = CGPoint(x: 0.5, y: 0.5)
            glow.endPoint = CGPoint(x: 1.0, y: 1.0)
            glow.opacity = 0.0
            glow.actions = [
                "colors": NSNull(),
                "bounds": NSNull(),
                "position": NSNull(),
                "opacity": NSNull(),
                "startPoint": NSNull(),
                "endPoint": NSNull()
            ]
            bezelView.layer?.addSublayer(glow)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Pass clicks outside the visible black bezel straight through to menu bar / windows underneath.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bezelView.frame.contains(local) else { return nil }
        return super.hitTest(point)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bezelView.frame.insetBy(dx: -4, dy: -2),
            options: [.mouseEnteredAndExited, .activeAlways],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }
}

/// Manages the borderless floating NSPanel embedded directly into the MacBook notch.
/// Drives width, height, corner radius, inner animated album-art glow, and content choreography
/// from a single damped spring physics loop on `CADisplayLink` (120 Hz ProMotion ready, 0% CPU idle).
@MainActor
final class NotchPanelController {
    enum State: Equatable {
        case hidden
        case compact
        case expanded
    }

    private struct SpringValue {
        var value: CGFloat
        var velocity: CGFloat = 0
        var target: CGFloat

        mutating func step(dt: CGFloat, stiffness: CGFloat, damping: CGFloat) -> Bool {
            let displacement = value - target
            let force = -stiffness * displacement - damping * velocity
            velocity += force * dt
            value += velocity * dt
            if abs(displacement) < 0.08 && abs(velocity) < 0.12 {
                value = target
                velocity = 0
                return true
            }
            return false
        }

        mutating func snap(to newValue: CGFloat) {
            value = newValue
            target = newValue
            velocity = 0
        }
    }

    private let panel: NSPanel
    private let containerView = IslandContainerView()
    private let compactLeftArt = NSImageView()
    /// Single shared visualizer view moved smoothly between the compact right wing and expanded mini player.
    private let waveformView = WaveformRibbonView(frame: .zero)
    private let miniPlayer = MiniPlayerView(frame: .zero)

    private let settings = IslandSettings.shared
    private var metrics: NotchMetrics?
    private var state: State = .hidden
    private var isUserEnabled = true
    private var isAudioActive = false
    private var isHovered = false
    private var currentGlowColor: NSColor = NSColor(srgbRed: 0.35, green: 0.72, blue: 1.0, alpha: 1.0)
    private var latestBassEnergy: CGFloat = 0
    private var latestMidEnergy: CGFloat = 0
    private var glowPhase: CGFloat = 0
    private var collapseWorkItem: DispatchWorkItem?
    nonisolated(unsafe) private var screenObserver: NSObjectProtocol?

    // Spring-animated geometry & visual properties
    private var springWidth = SpringValue(value: 179, target: 179)
    private var springHeight = SpringValue(value: 32, target: 32)
    private var springRadius = SpringValue(value: 12, target: 12)
    private var springGlow = SpringValue(value: 0, target: 0)
    private var springExpandedContent = SpringValue(value: 0, target: 0)
    private var springCompactContent = SpringValue(value: 0, target: 0)
    private var springStiffness: CGFloat = 320
    private var springDamping: CGFloat = 22
    nonisolated(unsafe) private var springLink: CADisplayLink?
    private var isSpringAnimating = false

    /// Small transparent buffer around the bezel so spring overshoot never clips.
    private let bounceMarginX: CGFloat = 24
    private let bounceMarginBottom: CGFloat = 20

    var onPrevious: (() -> Void)? {
        didSet { miniPlayer.onPrevious = onPrevious }
    }
    var onPlayPause: (() -> Void)? {
        didSet { miniPlayer.onPlayPause = onPlayPause }
    }
    var onNext: (() -> Void)? {
        didSet { miniPlayer.onNext = onNext }
    }
    var onSeek: ((Double) -> Void)? {
        didSet { miniPlayer.onSeek = onSeek }
    }
    var onExpandedChanged: ((Bool) -> Void)?

    init() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 120),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.acceptsMouseMovedEvents = true
        self.panel = panel

        setupViews()
        applySettings()
        refreshScreenMetrics()

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshScreenMetrics()
            }
        }
    }

    deinit {
        springLink?.invalidate()
        springLink = nil
        if let observer = screenObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func setupViews() {
        containerView.onHoverChanged = { [weak self] hovering in
            self?.handleHoverChange(hovering)
        }

        // Compact left wing: rounded album art or music note glyph
        compactLeftArt.wantsLayer = true
        compactLeftArt.layer?.cornerRadius = 5.5
        compactLeftArt.layer?.masksToBounds = true
        compactLeftArt.imageScaling = .scaleProportionallyUpOrDown
        compactLeftArt.image = makeCompactFallbackIcon()
        compactLeftArt.translatesAutoresizingMaskIntoConstraints = true

        // Single shared live visualizer (compact wing + expanded mini player)
        waveformView.translatesAutoresizingMaskIntoConstraints = true

        // Expanded mini player sits *above* the inner animated glow layers
        miniPlayer.wantsLayer = true
        miniPlayer.alphaValue = 0
        miniPlayer.isHidden = true
        miniPlayer.translatesAutoresizingMaskIntoConstraints = true

        containerView.bezelView.addSubview(compactLeftArt)
        containerView.bezelView.addSubview(miniPlayer)
        containerView.bezelView.addSubview(waveformView)

        panel.contentView = containerView
        updateGlowGradientColors()
    }

    private func updateGlowGradientColors() {
        var hue: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0, alpha: CGFloat = 0
        currentGlowColor.getHue(&hue, saturation: &sat, brightness: &bri, alpha: &alpha)

        let shiftedHue = (hue + 0.11).truncatingRemainder(dividingBy: 1.0)
        let secondaryColor = NSColor(
            hue: shiftedHue,
            saturation: min(1.0, sat * 1.15),
            brightness: min(1.0, max(0.75, bri)),
            alpha: 1.0
        )

        containerView.primaryGlowLayer.colors = [
            currentGlowColor.withAlphaComponent(0.68).cgColor,
            currentGlowColor.withAlphaComponent(0.28).cgColor,
            currentGlowColor.withAlphaComponent(0.0).cgColor
        ]
        containerView.primaryGlowLayer.locations = [0.0, 0.48, 1.0]

        containerView.secondaryGlowLayer.colors = [
            secondaryColor.withAlphaComponent(0.56).cgColor,
            secondaryColor.withAlphaComponent(0.20).cgColor,
            secondaryColor.withAlphaComponent(0.0).cgColor
        ]
        containerView.secondaryGlowLayer.locations = [0.0, 0.52, 1.0]
    }

    private func updatePanelCanvasFrame() {
        guard let metrics else { return }
        let compactWidth: CGFloat = metrics.hasPhysicalNotch
            ? max(120, metrics.notchWidth + settings.compactBaseWidthOffset + settings.leftWingWidth + settings.rightWingWidth)
            : max(120, 110 + settings.compactBaseWidthOffset + settings.rightWingWidth)
        let compactHeight = max(22, metrics.notchHeight + settings.compactHeightOffset)
        let maxBezelW = max(compactWidth, settings.expandedWidth)
        let maxBezelH = max(compactHeight, metrics.notchHeight + settings.expandedExtraHeight)
        let canvasW = maxBezelW + bounceMarginX * 2
        let canvasH = maxBezelH + bounceMarginBottom
        let frame = metrics.centeredPanelFrame(width: canvasW, height: canvasH)
        if panel.frame != frame {
            panel.setFrame(frame, display: false)
        }
    }

    private func renderSpringFrame() {
        let canvas = containerView.bounds
        let compactH = max(22, (metrics?.notchHeight ?? 32) + settings.compactHeightOffset)
        let w = max(20, springWidth.value)
        let h = max(compactH * 0.85, springHeight.value)

        let bezelX = (canvas.width - w) * 0.5
        let bezelY = canvas.height - h
        let bezelFrame = NSRect(x: bezelX, y: bezelY, width: w, height: h)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        containerView.bezelView.frame = bezelFrame
        containerView.bezelView.layer?.cornerRadius = max(8, springRadius.value)

        // Two drifting, beat-breathing inner radial glow blobs clipped inside the black bezel.
        let baseGlowOpacity = max(0, min(1, springGlow.value))
        let bassPulse = 1.0 + latestBassEnergy * 0.42
        let midPulse = 1.0 + latestMidEnergy * 0.36

        let primaryW = w * 0.86 * bassPulse
        let primaryH = h * 1.15 * bassPulse
        let primaryX = w * (0.28 + 0.24 * sin(glowPhase * 0.85))
        let primaryY = h * (0.26 + 0.14 * cos(glowPhase * 0.65))
        containerView.primaryGlowLayer.frame = CGRect(
            x: primaryX - primaryW * 0.5,
            y: primaryY - primaryH * 0.5,
            width: primaryW,
            height: primaryH
        )
        containerView.primaryGlowLayer.opacity = Float(min(1.0, baseGlowOpacity * (0.72 + latestBassEnergy * 0.45)))

        let secondaryW = w * 0.78 * midPulse
        let secondaryH = h * 1.05 * midPulse
        let secondaryX = w * (0.72 + 0.22 * cos(glowPhase * 0.72 + 1.4))
        let secondaryY = h * (0.32 + 0.16 * sin(glowPhase * 0.58 + 0.8))
        containerView.secondaryGlowLayer.frame = CGRect(
            x: secondaryX - secondaryW * 0.5,
            y: secondaryY - secondaryH * 0.5,
            width: secondaryW,
            height: secondaryH
        )
        containerView.secondaryGlowLayer.opacity = Float(min(1.0, baseGlowOpacity * (0.58 + latestMidEnergy * 0.40)))

        // Compact wings stay anchored to the top notch strip edges as the bezel springs open.
        let artSize: CGFloat = 18
        let waveW = max(24, settings.rightWingWidth - 10)
        let waveH: CGFloat = 19
        let compactAlpha = max(0, min(1, springCompactContent.value))
        let compactScale = 0.86 + 0.14 * compactAlpha

        compactLeftArt.frame = NSRect(
            x: 8,
            y: h - compactH + (compactH - artSize) * 0.5,
            width: artSize,
            height: artSize
        )
        compactLeftArt.alphaValue = compactAlpha
        compactLeftArt.layer?.transform = CATransform3DMakeScale(compactScale, compactScale, 1)

        // Expanded mini player subtly scales & settles into place over the inner glow.
        let expProgress = max(0, min(1, springExpandedContent.value))
        let expScale = 0.92 + 0.08 * expProgress
        let expYOffset = (1.0 - expProgress) * 8.0
        let targetW = max(1, settings.expandedWidth)
        let targetH = max(1, settings.expandedExtraHeight)
        miniPlayer.frame = NSRect(
            x: (w - targetW) * 0.5,
            y: expYOffset,
            width: targetW,
            height: targetH
        )
        miniPlayer.alphaValue = expProgress
        miniPlayer.isHidden = expProgress < 0.01 && state != .expanded
        miniPlayer.layer?.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        miniPlayer.layer?.position = CGPoint(x: w * 0.5, y: expYOffset + targetH * 0.5)
        miniPlayer.layer?.transform = CATransform3DMakeScale(expScale, expScale, 1)

        // Smoothly morph the single shared visualizer from compact right wing → mini-player slot!
        let compactWaveFrame = CGRect(
            x: w - waveW - 8,
            y: h - compactH + (compactH - waveH) * 0.5,
            width: waveW,
            height: waveH
        )
        let slot = miniPlayer.waveformSlotFrame
        let expandedWaveFrame = CGRect(
            x: miniPlayer.frame.minX + slot.minX,
            y: miniPlayer.frame.minY + slot.minY,
            width: slot.width,
            height: slot.height
        )
        let t = expProgress
        waveformView.frame = CGRect(
            x: compactWaveFrame.minX + (expandedWaveFrame.minX - compactWaveFrame.minX) * t,
            y: compactWaveFrame.minY + (expandedWaveFrame.minY - compactWaveFrame.minY) * t,
            width: compactWaveFrame.width + (expandedWaveFrame.width - compactWaveFrame.width) * t,
            height: compactWaveFrame.height + (expandedWaveFrame.height - compactWaveFrame.height) * t
        )
        waveformView.alphaValue = max(compactAlpha, expProgress)

        if let metrics, !metrics.hasPhysicalNotch {
            containerView.bezelView.alphaValue = (state == .hidden) ? max(0, min(1, springCompactContent.value)) : 1.0
        } else {
            containerView.bezelView.alphaValue = 1.0
        }

        CATransaction.commit()
    }

    private func startSpringLoop() {
        guard !isSpringAnimating else { return }
        isSpringAnimating = true
        let link = containerView.displayLink(target: self, selector: #selector(handleSpringTick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        springLink = link
    }

    private func stopSpringLoop() {
        isSpringAnimating = false
        springLink?.invalidate()
        springLink = nil
        containerView.updateTrackingAreas()
    }

    @objc private func handleSpringTick(_ sender: CADisplayLink) {
        let dt = CGFloat(min(0.032, max(0.004, sender.targetTimestamp - sender.timestamp)))

        let s1 = springWidth.step(dt: dt, stiffness: springStiffness, damping: springDamping)
        let s2 = springHeight.step(dt: dt, stiffness: springStiffness, damping: springDamping)
        let s3 = springRadius.step(dt: dt, stiffness: springStiffness, damping: springDamping + 4)
        let s4 = springGlow.step(dt: dt, stiffness: 190, damping: 20)
        let s5 = springExpandedContent.step(dt: dt, stiffness: 260, damping: 24)
        let s6 = springCompactContent.step(dt: dt, stiffness: 320, damping: 26)

        // Keep the inner glow alive & drifting whenever expanded.
        let keepGlowAlive = (state == .expanded && settings.glowIntensity > 0.01)
        if keepGlowAlive {
            let speedBoost = 1.0 + latestBassEnergy * 1.4
            glowPhase += dt * 1.15 * speedBoost
        }

        renderSpringFrame()

        if s1 && s2 && s3 && s4 && s5 && s6 && !keepGlowAlive {
            stopSpringLoop()
        }
    }

    private func makeCompactFallbackIcon() -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
            .applying(.init(hierarchicalColor: NSColor(white: 0.9, alpha: 0.9)))
        return NSImage(systemSymbolName: "waveform", accessibilityDescription: "Wave")?.withSymbolConfiguration(config)
    }

    func applySettings() {
        waveformView.applySettings(settings)
        updateGlowGradientColors()
        updatePanelCanvasFrame()
        applyState(state, animated: false)
    }

    func refreshScreenMetrics() {
        metrics = NotchMetrics.detectPreferredScreen()
        guard let metrics else { return }

        if metrics.hasPhysicalNotch {
            containerView.bezelView.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        } else {
            containerView.bezelView.layer?.maskedCorners = [
                .layerMinXMinYCorner, .layerMaxXMinYCorner,
                .layerMinXMaxYCorner, .layerMaxXMaxYCorner
            ]
        }

        updatePanelCanvasFrame()
        applyState(state, animated: false)
    }

    func setEnabled(_ enabled: Bool) {
        isUserEnabled = enabled
        if !enabled {
            isHovered = false
            applyState(.hidden, animated: true)
        } else if isAudioActive {
            applyState(.compact, animated: true)
        }
    }

    func updateSpectrum(bands: [Float], rms: Float, active: Bool) {
        let wasActive = isAudioActive
        isAudioActive = active

        if bands.count >= 3 {
            let bassTarget = CGFloat(min(1.0, bands[0] * 1.1))
            let midTarget = CGFloat(min(1.0, (bands[1] + bands[2]) * 0.55))
            latestBassEnergy += (bassTarget - latestBassEnergy) * 0.45
            latestMidEnergy += (midTarget - latestMidEnergy) * 0.35
        } else if !active {
            latestBassEnergy *= 0.8
            latestMidEnergy *= 0.8
        }

        waveformView.updateSpectrum(bands: bands, rms: rms, active: active && state != .hidden)

        guard isUserEnabled else { return }
        if active && !wasActive {
            applyState(isHovered ? .expanded : .compact, animated: true)
        } else if !active && wasActive && !isHovered {
            applyState(.hidden, animated: true)
        }
    }

    func updateWaveform(samples: [Float]) {
        guard isUserEnabled, settings.visualizerStyle == .oscilloscope, state != .hidden else { return }
        waveformView.updateWaveform(samples: samples)
    }

    func updateTrack(_ track: TrackMetadata) {
        if let art = track.artwork {
            compactLeftArt.image = art
            compactLeftArt.imageScaling = .scaleProportionallyUpOrDown
        } else {
            compactLeftArt.image = makeCompactFallbackIcon()
            compactLeftArt.imageScaling = .scaleNone
        }

        if let vibrant = track.dominantColor {
            currentGlowColor = vibrant
            waveformView.accentColor = vibrant
            updateGlowGradientColors()
        }

        miniPlayer.update(with: track, audioActive: isAudioActive)
    }

    func updateProgress(position: TimeInterval, duration: TimeInterval) {
        miniPlayer.updateProgress(position: position, duration: duration)
    }

    private func handleHoverChange(_ hovering: Bool) {
        isHovered = hovering
        collapseWorkItem?.cancel()

        guard isUserEnabled else { return }

        if hovering {
            applyState(.expanded, animated: true)
        } else {
            let item = DispatchWorkItem { [weak self] in
                guard let self, !self.isHovered else { return }
                let target: State = self.isAudioActive ? .compact : .hidden
                self.applyState(target, animated: true)
            }
            collapseWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: item)
        }
    }

    private func applyState(_ newState: State, animated: Bool) {
        guard let metrics else { return }
        let wasExpanded = (state == .expanded)
        state = newState
        let isNowExpanded = (newState == .expanded)
        if wasExpanded != isNowExpanded {
            onExpandedChanged?(isNowExpanded)
        }

        let compactWidth: CGFloat = metrics.hasPhysicalNotch
            ? max(120, metrics.notchWidth + settings.compactBaseWidthOffset + settings.leftWingWidth + settings.rightWingWidth)
            : max(120, 110 + settings.compactBaseWidthOffset + settings.rightWingWidth)
        let compactHeight = max(22, metrics.notchHeight + settings.compactHeightOffset)

        let targetW: CGFloat
        let targetH: CGFloat
        let targetR: CGFloat
        let targetGlow: CGFloat
        let targetExp: CGFloat
        let targetComp: CGFloat

        switch newState {
        case .hidden:
            targetW = metrics.hasPhysicalNotch
                ? max(120, metrics.notchWidth + settings.compactBaseWidthOffset)
                : 100
            targetH = compactHeight
            targetR = 12
            targetGlow = 0
            targetExp = 0
            targetComp = 0
            springStiffness = 380
            springDamping = 28
            waveformView.stopAnimating()

        case .compact:
            targetW = compactWidth
            targetH = compactHeight
            targetR = metrics.hasPhysicalNotch ? 14 : 15
            targetGlow = 0
            targetExp = 0
            targetComp = 1
            springStiffness = 320
            springDamping = 21
            if isAudioActive {
                waveformView.startAnimating()
            }

        case .expanded:
            targetW = max(compactWidth, settings.expandedWidth)
            targetH = metrics.notchHeight + settings.expandedExtraHeight
            targetR = 22
            targetGlow = settings.glowIntensity
            targetExp = 1
            targetComp = 0
            springStiffness = 290
            springDamping = 19.5
            miniPlayer.isHidden = false
            if isAudioActive {
                waveformView.startAnimating()
            }
        }

        if newState != .hidden || metrics.hasPhysicalNotch {
            panel.orderFrontRegardless()
        }

        if animated {
            springWidth.target = targetW
            springHeight.target = targetH
            springRadius.target = targetR
            springGlow.target = targetGlow
            springExpandedContent.target = targetExp
            springCompactContent.target = targetComp
            startSpringLoop()
        } else {
            springWidth.snap(to: targetW)
            springHeight.snap(to: targetH)
            springRadius.snap(to: targetR)
            springGlow.snap(to: targetGlow)
            springExpandedContent.snap(to: targetExp)
            springCompactContent.snap(to: targetComp)
            if newState == .expanded && settings.glowIntensity > 0.01 {
                startSpringLoop()
            } else {
                stopSpringLoop()
            }
            renderSpringFrame()
        }
    }
}
