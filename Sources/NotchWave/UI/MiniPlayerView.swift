import AppKit

/// Sleek clickable & scrubbable progress bar tinted by the current album art color.
final class ProgressBarView: NSView {
    var progress: Double = 0 {
        didSet {
            progress = min(1.0, max(0.0, progress))
            needsLayout = true
        }
    }
    var fillColor: NSColor = NSColor(srgbRed: 0.45, green: 0.78, blue: 1.0, alpha: 1.0) {
        didSet {
            fillLayer.backgroundColor = fillColor.cgColor
        }
    }
    var onSeek: ((Double) -> Void)?

    private let trackLayer = CALayer()
    private let fillLayer = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        trackLayer.backgroundColor = NSColor(white: 1.0, alpha: 0.18).cgColor
        trackLayer.cornerRadius = 2.0
        trackLayer.actions = ["bounds": NSNull(), "position": NSNull()]
        fillLayer.backgroundColor = fillColor.cgColor
        fillLayer.cornerRadius = 2.0
        fillLayer.actions = ["bounds": NSNull(), "position": NSNull()]
        layer?.addSublayer(trackLayer)
        layer?.addSublayer(fillLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        let barHeight: CGFloat = 3.5
        let y = (bounds.height - barHeight) / 2.0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trackLayer.frame = CGRect(x: 0, y: y, width: bounds.width, height: barHeight)
        fillLayer.frame = CGRect(x: 0, y: y, width: max(0, bounds.width * CGFloat(progress)), height: barHeight)
        CATransaction.commit()
    }

    override func mouseDown(with event: NSEvent) {
        handleScrub(event)
    }

    override func mouseDragged(with event: NSEvent) {
        handleScrub(event)
    }

    private func handleScrub(_ event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        guard bounds.width > 0 else { return }
        let fraction = Double(max(0, min(1, local.x / bounds.width)))
        progress = fraction
        onSeek?(fraction)
    }
}

/// Pure AppKit hover-expanded mini player with album art, title/artist, live visualizer,
/// transport controls, and a scrubbable progress bar.
final class MiniPlayerView: NSView {
    var onPrevious: (() -> Void)?
    var onPlayPause: (() -> Void)?
    var onNext: (() -> Void)?
    var onSeek: ((Double) -> Void)? {
        didSet { progressBar.onSeek = onSeek }
    }

    private let artworkView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "System Audio")
    private let artistLabel = NSTextField(labelWithString: "Listening live")
    private let elapsedLabel = NSTextField(labelWithString: "0:00")
    private let durationLabel = NSTextField(labelWithString: "0:00")
    private let progressBar = ProgressBarView(frame: .zero)
    private let prevButton = NSButton()
    private let playPauseButton = NSButton()
    private let nextButton = NSButton()

    /// Exposed so the shared visualizer view can slot neatly inside the expanded mini player
    /// without allocating a second duplicate set of Core Animation layers.
    var waveformSlotFrame: CGRect {
        let x: CGFloat = 14 + 38 + 10
        let controlsReserve: CGFloat = 90
        let w = max(40, bounds.width - x - controlsReserve)
        let y: CGFloat = bounds.height - 6 - 38 - 2
        return CGRect(x: x, y: max(22, y), width: w, height: 14)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
    }

    private func setupUI() {
        wantsLayer = true

        // Artwork thumbnail
        artworkView.wantsLayer = true
        artworkView.layer?.cornerRadius = 8
        artworkView.layer?.masksToBounds = true
        artworkView.layer?.backgroundColor = NSColor(white: 0.14, alpha: 1.0).cgColor
        artworkView.imageScaling = .scaleProportionallyUpOrDown
        artworkView.image = makeFallbackSymbol()
        artworkView.translatesAutoresizingMaskIntoConstraints = false

        // Track title
        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        // Artist / subtitle
        artistLabel.font = .systemFont(ofSize: 10.5, weight: .regular)
        artistLabel.textColor = NSColor(white: 0.72, alpha: 1.0)
        artistLabel.lineBreakMode = .byTruncatingTail
        artistLabel.maximumNumberOfLines = 1
        artistLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        artistLabel.translatesAutoresizingMaskIntoConstraints = false

        // Time labels
        for lbl in [elapsedLabel, durationLabel] {
            lbl.font = .monospacedDigitSystemFont(ofSize: 9.5, weight: .medium)
            lbl.textColor = NSColor(white: 0.62, alpha: 1.0)
            lbl.translatesAutoresizingMaskIntoConstraints = false
        }

        progressBar.translatesAutoresizingMaskIntoConstraints = false

        // Transport controls
        configureIconButton(prevButton, symbol: "backward.fill", pointSize: 10.5, action: #selector(handlePrev))
        configureIconButton(playPauseButton, symbol: "pause.fill", pointSize: 13, action: #selector(handlePlayPause))
        configureIconButton(nextButton, symbol: "forward.fill", pointSize: 10.5, action: #selector(handleNext))

        let textStack = NSStackView(views: [titleLabel, artistLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1
        textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textStack.translatesAutoresizingMaskIntoConstraints = false

        let controlsStack = NSStackView(views: [prevButton, playPauseButton, nextButton])
        controlsStack.orientation = .horizontal
        controlsStack.alignment = .centerY
        controlsStack.spacing = 10
        controlsStack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(artworkView)
        addSubview(textStack)
        addSubview(controlsStack)
        addSubview(elapsedLabel)
        addSubview(progressBar)
        addSubview(durationLabel)

        NSLayoutConstraint.activate([
            artworkView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            artworkView.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            artworkView.widthAnchor.constraint(equalToConstant: 38),
            artworkView.heightAnchor.constraint(equalToConstant: 38),

            textStack.leadingAnchor.constraint(equalTo: artworkView.trailingAnchor, constant: 10),
            textStack.topAnchor.constraint(equalTo: artworkView.topAnchor, constant: -1),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: controlsStack.leadingAnchor, constant: -8),

            controlsStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            controlsStack.centerYAnchor.constraint(equalTo: artworkView.centerYAnchor),

            elapsedLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            elapsedLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),

            durationLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            durationLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),

            progressBar.leadingAnchor.constraint(equalTo: elapsedLabel.trailingAnchor, constant: 7),
            progressBar.trailingAnchor.constraint(equalTo: durationLabel.leadingAnchor, constant: -7),
            progressBar.centerYAnchor.constraint(equalTo: elapsedLabel.centerYAnchor),
            progressBar.heightAnchor.constraint(equalToConstant: 12)
        ])
    }

    private func configureIconButton(_ button: NSButton, symbol: String, pointSize: CGFloat, action: Selector) {
        button.isBordered = false
        button.bezelStyle = .shadowlessSquare
        button.target = self
        button.action = action
        button.contentTintColor = .white
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: symbol)?.withSymbolConfiguration(config)
        button.translatesAutoresizingMaskIntoConstraints = false
    }

    private func makeFallbackSymbol() -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
            .applying(.init(hierarchicalColor: NSColor(white: 0.78, alpha: 1.0)))
        return NSImage(systemSymbolName: "music.note", accessibilityDescription: "Music")?.withSymbolConfiguration(config)
    }

    func update(with track: TrackMetadata, audioActive: Bool) {
        if track.title.isEmpty {
            titleLabel.stringValue = audioActive ? "System Audio" : "Nothing Playing"
            artistLabel.stringValue = audioActive ? "Live visualizer" : "Play music to wake"
        } else {
            titleLabel.stringValue = track.title
            artistLabel.stringValue = track.displaySubtitle.isEmpty ? track.source.rawValue : track.displaySubtitle
        }

        if let art = track.artwork {
            artworkView.image = art
            artworkView.imageScaling = .scaleProportionallyUpOrDown
        } else {
            artworkView.image = makeFallbackSymbol()
            artworkView.imageScaling = .scaleNone
        }

        let accent = track.dominantColor ?? NSColor(srgbRed: 0.35, green: 0.75, blue: 1.0, alpha: 1.0)
        progressBar.fillColor = accent
        updateProgress(position: track.position, duration: track.duration)

        let symbolName = (track.isPlaying || (track.title.isEmpty && audioActive)) ? "pause.fill" : "play.fill"
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        playPauseButton.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: symbolName)?
            .withSymbolConfiguration(config)
    }

    func updateProgress(position: TimeInterval, duration: TimeInterval) {
        guard duration > 0.1 else {
            elapsedLabel.stringValue = "--:--"
            durationLabel.stringValue = "--:--"
            progressBar.progress = 0
            return
        }
        elapsedLabel.stringValue = formatTime(position)
        durationLabel.stringValue = formatTime(duration)
        progressBar.progress = position / duration
    }

    private func formatTime(_ seconds: TimeInterval) -> String {
        let clamped = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", clamped / 60, clamped % 60)
    }

    @objc private func handlePrev() { onPrevious?() }
    @objc private func handlePlayPause() { onPlayPause?() }
    @objc private func handleNext() { onNext?() }
}
