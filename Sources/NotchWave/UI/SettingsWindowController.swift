import AppKit

/// Modern, tabbed native AppKit preferences window for NotchWave.
/// Uses grouped rounded cards, SF Symbols, visual style tiles, and live value badges.
/// Released immediately when closed so NotchWave stays at ~16 MB idle footprint.
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let settings = IslandSettings.shared
    var onClose: (() -> Void)?

    private let tabControl = NSSegmentedControl()
    private let tabContainer = NSView()
    private var tabViews: [NSView] = []

    // Style tile buttons (Visualizer tab)
    private var styleCards: [(VisualizerStyle, StyleCardButton)] = []

    // Sliders & controls
    private let baseWidthSlider = NSSlider()
    private let compactHeightSlider = NSSlider()
    private let leftWingSlider = NSSlider()
    private let rightWingSlider = NSSlider()
    private let expWidthSlider = NSSlider()
    private let expHeightSlider = NSSlider()

    private let sensitivitySlider = NSSlider()
    private let speedSlider = NSSlider()
    private let layerSlider = NSSlider()
    private let glowSlider = NSSlider()

    private let scopeColorPopup = NSPopUpButton()
    private let scopeTimebaseSlider = NSSlider()
    private let scopeTriggerCheck = NSButton(checkboxWithTitle: "Rising-Edge Trigger Lock", target: nil, action: nil)
    private let scopeGridCheck = NSButton(checkboxWithTitle: "CRT Graticule Grid", target: nil, action: nil)
    private let scopeTrailCheck = NSButton(checkboxWithTitle: "Phosphor Persistence Trail", target: nil, action: nil)
    private let scopeStatusBadge = NSTextField(labelWithString: "")
    private let scopeEnableButton = NSButton()

    private var valueLabels: [ObjectIdentifier: NSTextField] = [:]

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 416, height: 392),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "NotchWave Settings"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = true
        window.backgroundColor = .windowBackgroundColor
        window.center()
        self.init(window: window)
        window.delegate = self
        buildUI()
        syncControlsFromSettings()
        switchTab(to: 0)
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }

    func show() {
        syncControlsFromSettings()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - UI Construction

    private func buildUI() {
        guard let root = window?.contentView else { return }

        // Header row: icon + title + subtitle
        let headerIcon = NSImageView()
        let iconCfg = NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
            .applying(.init(hierarchicalColor: .controlAccentColor))
        headerIcon.image = NSImage(systemSymbolName: "waveform.circle.fill", accessibilityDescription: "NotchWave")?
            .withSymbolConfiguration(iconCfg)

        let titleLabel = NSTextField(labelWithString: "NotchWave")
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)

        let subtitleLabel = NSTextField(labelWithString: "Notch visualizer & mini player")
        subtitleLabel.font = .systemFont(ofSize: 11, weight: .regular)
        subtitleLabel.textColor = .secondaryLabelColor

        let titleStack = NSStackView(views: [titleLabel, subtitleLabel])
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 1

        let headerRow = NSStackView(views: [headerIcon, titleStack, NSView()])
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 10
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        // Segmented tab switcher
        tabControl.segmentCount = 3
        tabControl.trackingMode = .selectOne
        tabControl.segmentStyle = .rounded
        tabControl.setLabel("Visualizer", forSegment: 0)
        tabControl.setLabel("Dimensions", forSegment: 1)
        tabControl.setLabel("Oscilloscope", forSegment: 2)
        tabControl.selectedSegment = 0
        tabControl.target = self
        tabControl.action = #selector(tabChanged(_:))
        tabControl.translatesAutoresizingMaskIntoConstraints = false

        // Tab content container
        tabContainer.translatesAutoresizingMaskIntoConstraints = false

        let visualizerTab = buildVisualizerTab()
        let dimensionsTab = buildDimensionsTab()
        let scopeTab = buildOscilloscopeTab()
        tabViews = [visualizerTab, dimensionsTab, scopeTab]

        for view in tabViews {
            view.translatesAutoresizingMaskIntoConstraints = false
            tabContainer.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: tabContainer.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: tabContainer.trailingAnchor),
                view.topAnchor.constraint(equalTo: tabContainer.topAnchor),
                view.bottomAnchor.constraint(lessThanOrEqualTo: tabContainer.bottomAnchor)
            ])
        }

        // Footer divider & buttons
        let footerLine = NSBox()
        footerLine.boxType = .separator
        footerLine.translatesAutoresizingMaskIntoConstraints = false

        let footprintLabel = NSTextField(labelWithString: "Native AppKit · ~16 MB RAM")
        footprintLabel.font = .systemFont(ofSize: 10.5, weight: .regular)
        footprintLabel.textColor = .tertiaryLabelColor

        let resetBtn = NSButton(title: "Reset Defaults", target: self, action: #selector(resetDefaults))
        resetBtn.bezelStyle = .rounded
        resetBtn.controlSize = .small

        let doneBtn = NSButton(title: "Done", target: self, action: #selector(closeWindow))
        doneBtn.bezelStyle = .rounded
        doneBtn.controlSize = .small
        doneBtn.keyEquivalent = "\r"

        let footerRow = NSStackView(views: [footprintLabel, NSView(), resetBtn, doneBtn])
        footerRow.orientation = .horizontal
        footerRow.alignment = .centerY
        footerRow.spacing = 8
        footerRow.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(headerRow)
        root.addSubview(tabControl)
        root.addSubview(tabContainer)
        root.addSubview(footerLine)
        root.addSubview(footerRow)

        NSLayoutConstraint.activate([
            headerRow.topAnchor.constraint(equalTo: root.topAnchor, constant: 26),
            headerRow.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            headerRow.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            tabControl.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 14),
            tabControl.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            tabControl.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            tabContainer.topAnchor.constraint(equalTo: tabControl.bottomAnchor, constant: 14),
            tabContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            tabContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            tabContainer.bottomAnchor.constraint(equalTo: footerLine.topAnchor, constant: -12),

            footerLine.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            footerLine.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            footerLine.bottomAnchor.constraint(equalTo: footerRow.topAnchor, constant: -10),

            footerRow.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            footerRow.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            footerRow.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12)
        ])
    }

    // MARK: - Tabs

    private func buildVisualizerTab() -> NSView {
        let stack = makeVerticalStack(spacing: 12)

        // Style selection card (2 rows of visual tiles)
        let styleCard = makeCard()
        let styleStack = makeVerticalStack(spacing: 8)
        styleStack.addArrangedSubview(makeCardTitle("STYLE", symbol: "sparkles"))

        let topRow = NSStackView()
        topRow.orientation = .horizontal
        topRow.distribution = .fillEqually
        topRow.spacing = 6

        let bottomRow = NSStackView()
        bottomRow.orientation = .horizontal
        bottomRow.distribution = .fillEqually
        bottomRow.spacing = 6

        let allStyles: [(VisualizerStyle, String, String)] = [
            (.multicolorRibbons, "Multicolor", "waveform.path.ecg"),
            (.albumTintedRibbons, "Album Tint", "paintpalette.fill"),
            (.equalizerBars, "Eq Bars", "chart.bar.fill"),
            (.minimalMonoWave, "Mono Wave", "water.waves"),
            (.oscilloscope, "Oscilloscope", "waveform.path")
        ]

        for (idx, item) in allStyles.enumerated() {
            let btn = StyleCardButton(title: item.1, symbolName: item.2)
            btn.target = self
            btn.action = #selector(styleTileClicked(_:))
            btn.tag = idx
            styleCards.append((item.0, btn))
            if idx < 3 {
                topRow.addArrangedSubview(btn)
            } else {
                bottomRow.addArrangedSubview(btn)
            }
        }
        styleStack.addArrangedSubview(topRow)
        styleStack.addArrangedSubview(bottomRow)
        topRow.widthAnchor.constraint(equalTo: styleStack.widthAnchor).isActive = true
        bottomRow.widthAnchor.constraint(equalTo: styleStack.widthAnchor).isActive = true

        embed(styleStack, in: styleCard)
        stack.addArrangedSubview(styleCard)
        styleCard.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        // Tuning card
        let tuningCard = makeCard()
        let tuningStack = makeVerticalStack(spacing: 8)
        tuningStack.addArrangedSubview(makeCardTitle("TUNING & INNER GLOW", symbol: "slider.horizontal.3"))
        tuningStack.addArrangedSubview(makeSliderRow("Aggressiveness", slider: sensitivitySlider, min: 0.6, max: 2.6))
        tuningStack.addArrangedSubview(makeSliderRow("Wave Speed", slider: speedSlider, min: 0.4, max: 2.4))
        tuningStack.addArrangedSubview(makeSliderRow("Wave Layers", slider: layerSlider, min: 2, max: 5, integer: true))
        tuningStack.addArrangedSubview(makeSliderRow("Ambient Glow", slider: glowSlider, min: 0.0, max: 1.0))

        embed(tuningStack, in: tuningCard)
        stack.addArrangedSubview(tuningCard)
        tuningCard.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        return stack
    }

    private func buildDimensionsTab() -> NSView {
        let stack = makeVerticalStack(spacing: 12)

        // Compact (before expand) card
        let compactCard = makeCard()
        let compactStack = makeVerticalStack(spacing: 8)
        compactStack.addArrangedSubview(makeCardTitle("BEFORE EXPANDED (COMPACT NOTCH)", symbol: "rectangle.topthird.inset.filled"))
        compactStack.addArrangedSubview(makeSliderRow("Width Offset", slider: baseWidthSlider, min: -24, max: 60))
        compactStack.addArrangedSubview(makeSliderRow("Height Offset", slider: compactHeightSlider, min: -4, max: 20))
        compactStack.addArrangedSubview(makeSliderRow("Left Wing", slider: leftWingSlider, min: 22, max: 64))
        compactStack.addArrangedSubview(makeSliderRow("Right Wing", slider: rightWingSlider, min: 34, max: 96))

        embed(compactStack, in: compactCard)
        stack.addArrangedSubview(compactCard)
        compactCard.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        // Expanded card
        let expandedCard = makeCard()
        let expandedStack = makeVerticalStack(spacing: 8)
        expandedStack.addArrangedSubview(makeCardTitle("EXPANDED MINI PLAYER", symbol: "rectangle.expand.vertical"))
        expandedStack.addArrangedSubview(makeSliderRow("Expanded Width", slider: expWidthSlider, min: 248, max: 400))
        expandedStack.addArrangedSubview(makeSliderRow("Expanded Height", slider: expHeightSlider, min: 52, max: 100))

        embed(expandedStack, in: expandedCard)
        stack.addArrangedSubview(expandedCard)
        expandedCard.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        return stack
    }

    private func buildOscilloscopeTab() -> NSView {
        let stack = makeVerticalStack(spacing: 12)

        // Status banner card
        let statusCard = makeCard()
        let statusRow = NSStackView()
        statusRow.orientation = .horizontal
        statusRow.alignment = .centerY
        statusRow.spacing = 8

        scopeStatusBadge.font = .systemFont(ofSize: 11.5, weight: .medium)
        scopeEnableButton.title = "Switch to Oscilloscope"
        scopeEnableButton.bezelStyle = .rounded
        scopeEnableButton.controlSize = .small
        scopeEnableButton.target = self
        scopeEnableButton.action = #selector(activateOscilloscope)

        statusRow.addArrangedSubview(scopeStatusBadge)
        statusRow.addArrangedSubview(NSView())
        statusRow.addArrangedSubview(scopeEnableButton)

        embed(statusRow, in: statusCard)
        stack.addArrangedSubview(statusCard)
        statusCard.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        // Scope controls card
        let scopeCard = makeCard()
        let scopeStack = makeVerticalStack(spacing: 10)
        scopeStack.addArrangedSubview(makeCardTitle("CRT TRACE & TRIGGER", symbol: "waveform.path.ecg"))

        scopeColorPopup.addItems(withTitles: OscilloscopeColor.allCases.map(\.rawValue))
        scopeColorPopup.controlSize = .small
        scopeColorPopup.target = self
        scopeColorPopup.action = #selector(scopeColorChanged)
        let colorLabel = NSTextField(labelWithString: "Phosphor Color")
        colorLabel.font = .systemFont(ofSize: 12)
        let colorRow = NSStackView(views: [colorLabel, NSView(), scopeColorPopup])
        colorRow.orientation = .horizontal
        colorRow.alignment = .centerY
        scopeStack.addArrangedSubview(colorRow)
        colorRow.widthAnchor.constraint(equalTo: scopeStack.widthAnchor).isActive = true

        scopeStack.addArrangedSubview(makeSliderRow("Timebase Zoom", slider: scopeTimebaseSlider, min: 0.5, max: 3.0))

        let checkLine = NSBox()
        checkLine.boxType = .separator
        scopeStack.addArrangedSubview(checkLine)
        checkLine.widthAnchor.constraint(equalTo: scopeStack.widthAnchor).isActive = true

        for check in [scopeTriggerCheck, scopeGridCheck, scopeTrailCheck] {
            check.font = .systemFont(ofSize: 12)
            check.target = self
            check.action = #selector(scopeToggleChanged(_:))
            scopeStack.addArrangedSubview(check)
        }

        embed(scopeStack, in: scopeCard)
        stack.addArrangedSubview(scopeCard)
        scopeCard.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        return stack
    }

    // MARK: - Helpers

    private func makeCard() -> NSView {
        let card = NSView()
        card.wantsLayer = true
        card.layer?.cornerRadius = 10
        card.layer?.cornerCurve = .continuous
        card.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.65).cgColor
        card.layer?.borderWidth = 0.75
        card.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor
        card.translatesAutoresizingMaskIntoConstraints = false
        return card
    }

    private func makeCardTitle(_ text: String, symbol: String) -> NSStackView {
        let icon = NSImageView()
        let cfg = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
            .applying(.init(hierarchicalColor: .secondaryLabelColor))
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: text)?.withSymbolConfiguration(cfg)

        let lbl = NSTextField(labelWithString: text)
        lbl.font = .systemFont(ofSize: 10, weight: .semibold)
        lbl.textColor = .secondaryLabelColor

        let row = NSStackView(views: [icon, lbl])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 5
        return row
    }

    private func makeVerticalStack(spacing: CGFloat) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    private func embed(_ inner: NSView, in card: NSView) {
        inner.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(inner)
        NSLayoutConstraint.activate([
            inner.topAnchor.constraint(equalTo: card.topAnchor, constant: 11),
            inner.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -11),
            inner.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            inner.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12)
        ])
    }

    private func makeSliderRow(
        _ title: String,
        slider: NSSlider,
        min: Double,
        max: Double,
        integer: Bool = false
    ) -> NSStackView {
        let lbl = NSTextField(labelWithString: title)
        lbl.font = .systemFont(ofSize: 12)
        lbl.widthAnchor.constraint(equalToConstant: 108).isActive = true

        slider.minValue = min
        slider.maxValue = max
        slider.controlSize = .small
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(sliderChanged(_:))
        if integer {
            slider.numberOfTickMarks = Int(max - min) + 1
            slider.allowsTickMarkValuesOnly = true
        }

        let valueLabel = NSTextField(labelWithString: "")
        valueLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        valueLabel.textColor = .secondaryLabelColor
        valueLabel.alignment = .right
        valueLabel.widthAnchor.constraint(equalToConstant: 46).isActive = true
        valueLabels[ObjectIdentifier(slider)] = valueLabel

        let row = NSStackView(views: [lbl, slider, valueLabel])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }

    private func switchTab(to index: Int) {
        for (i, view) in tabViews.enumerated() {
            view.isHidden = (i != index)
        }
        tabControl.selectedSegment = index
    }

    // MARK: - Sync & Actions

    private func syncControlsFromSettings() {
        for (style, card) in styleCards {
            card.isSelected = (style == settings.visualizerStyle)
        }

        baseWidthSlider.doubleValue = Double(settings.compactBaseWidthOffset)
        compactHeightSlider.doubleValue = Double(settings.compactHeightOffset)
        leftWingSlider.doubleValue = Double(settings.leftWingWidth)
        rightWingSlider.doubleValue = Double(settings.rightWingWidth)
        expWidthSlider.doubleValue = Double(settings.expandedWidth)
        expHeightSlider.doubleValue = Double(settings.expandedExtraHeight)

        sensitivitySlider.doubleValue = Double(settings.sensitivity)
        speedSlider.doubleValue = Double(settings.waveSpeed)
        layerSlider.doubleValue = Double(settings.layerCount)
        glowSlider.doubleValue = Double(settings.glowIntensity)

        scopeColorPopup.selectItem(withTitle: settings.scopeColor.rawValue)
        scopeTimebaseSlider.doubleValue = Double(settings.scopeTimebase)
        scopeTriggerCheck.state = settings.scopeTriggerLock ? .on : .off
        scopeGridCheck.state = settings.scopeShowGrid ? .on : .off
        scopeTrailCheck.state = settings.scopePersistence ? .on : .off

        let scopeActive = (settings.visualizerStyle == .oscilloscope)
        scopeStatusBadge.stringValue = scopeActive ? "● Oscilloscope is active" : "○ Oscilloscope not active"
        scopeStatusBadge.textColor = scopeActive ? .systemGreen : .secondaryLabelColor
        scopeEnableButton.isHidden = scopeActive

        updateAllValueLabels()
    }

    private func updateAllValueLabels() {
        let bw = Int(baseWidthSlider.doubleValue.rounded())
        let ch = Int(compactHeightSlider.doubleValue.rounded())
        valueLabels[ObjectIdentifier(baseWidthSlider)]?.stringValue = bw >= 0 ? "+\(bw) pt" : "\(bw) pt"
        valueLabels[ObjectIdentifier(compactHeightSlider)]?.stringValue = ch >= 0 ? "+\(ch) pt" : "\(ch) pt"
        valueLabels[ObjectIdentifier(leftWingSlider)]?.stringValue = "\(Int(leftWingSlider.doubleValue.rounded())) pt"
        valueLabels[ObjectIdentifier(rightWingSlider)]?.stringValue = "\(Int(rightWingSlider.doubleValue.rounded())) pt"
        valueLabels[ObjectIdentifier(expWidthSlider)]?.stringValue = "\(Int(expWidthSlider.doubleValue.rounded())) pt"
        valueLabels[ObjectIdentifier(expHeightSlider)]?.stringValue = "\(Int(expHeightSlider.doubleValue.rounded())) pt"
        valueLabels[ObjectIdentifier(sensitivitySlider)]?.stringValue = String(format: "%.1f×", sensitivitySlider.doubleValue)
        valueLabels[ObjectIdentifier(speedSlider)]?.stringValue = String(format: "%.1f×", speedSlider.doubleValue)
        valueLabels[ObjectIdentifier(layerSlider)]?.stringValue = "\(Int(layerSlider.doubleValue.rounded()))"
        valueLabels[ObjectIdentifier(glowSlider)]?.stringValue = "\(Int((glowSlider.doubleValue * 100).rounded()))%"
        valueLabels[ObjectIdentifier(scopeTimebaseSlider)]?.stringValue = String(format: "%.1f×", scopeTimebaseSlider.doubleValue)
    }

    @objc private func tabChanged(_ sender: NSSegmentedControl) {
        switchTab(to: sender.selectedSegment)
    }

    @objc private func styleTileClicked(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < styleCards.count else { return }
        settings.visualizerStyle = styleCards[sender.tag].0
        syncControlsFromSettings()
    }

    @objc private func activateOscilloscope() {
        settings.visualizerStyle = .oscilloscope
        syncControlsFromSettings()
    }

    @objc private func scopeColorChanged() {
        guard let title = scopeColorPopup.selectedItem?.title,
              let color = OscilloscopeColor(rawValue: title) else { return }
        settings.scopeColor = color
    }

    @objc private func scopeToggleChanged(_ sender: NSButton) {
        let on = (sender.state == .on)
        if sender === scopeTriggerCheck {
            settings.scopeTriggerLock = on
        } else if sender === scopeGridCheck {
            settings.scopeShowGrid = on
        } else if sender === scopeTrailCheck {
            settings.scopePersistence = on
        }
    }

    @objc private func sliderChanged(_ sender: NSSlider) {
        if sender === baseWidthSlider {
            settings.compactBaseWidthOffset = CGFloat(sender.doubleValue)
        } else if sender === compactHeightSlider {
            settings.compactHeightOffset = CGFloat(sender.doubleValue)
        } else if sender === leftWingSlider {
            settings.leftWingWidth = CGFloat(sender.doubleValue)
        } else if sender === rightWingSlider {
            settings.rightWingWidth = CGFloat(sender.doubleValue)
        } else if sender === expWidthSlider {
            settings.expandedWidth = CGFloat(sender.doubleValue)
        } else if sender === expHeightSlider {
            settings.expandedExtraHeight = CGFloat(sender.doubleValue)
        } else if sender === sensitivitySlider {
            settings.sensitivity = CGFloat(sender.doubleValue)
        } else if sender === speedSlider {
            settings.waveSpeed = CGFloat(sender.doubleValue)
        } else if sender === layerSlider {
            settings.layerCount = Int(sender.doubleValue.rounded())
        } else if sender === glowSlider {
            settings.glowIntensity = CGFloat(sender.doubleValue)
        } else if sender === scopeTimebaseSlider {
            settings.scopeTimebase = CGFloat(sender.doubleValue)
        }
        updateAllValueLabels()
    }

    @objc private func resetDefaults() {
        settings.resetToDefaults()
        syncControlsFromSettings()
    }

    @objc private func closeWindow() {
        window?.close()
    }
}

/// Compact selectable tile button with SF Symbol icon & accent ring for picking visualizer styles.
private final class StyleCardButton: NSButton {
    var isSelected: Bool = false {
        didSet { updateAppearance() }
    }

    private let iconView = NSImageView()
    private let textLabel = NSTextField(labelWithString: "")

    init(title: String, symbolName: String) {
        super.init(frame: .zero)
        isBordered = false
        bezelStyle = .shadowlessSquare
        self.title = ""
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        translatesAutoresizingMaskIntoConstraints = false

        let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: title)?
            .withSymbolConfiguration(cfg)
        iconView.translatesAutoresizingMaskIntoConstraints = false

        textLabel.stringValue = title
        textLabel.font = .systemFont(ofSize: 10.5, weight: .medium)
        textLabel.alignment = .center
        textLabel.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [iconView, textLabel])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 3
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 44),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        updateAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    private func updateAppearance() {
        if isSelected {
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.16).cgColor
            layer?.borderWidth = 1.25
            layer?.borderColor = NSColor.controlAccentColor.cgColor
            iconView.contentTintColor = .controlAccentColor
            textLabel.textColor = .controlAccentColor
        } else {
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.04).cgColor
            layer?.borderWidth = 0.75
            layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.45).cgColor
            iconView.contentTintColor = .secondaryLabelColor
            textLabel.textColor = .labelColor
        }
    }
}
