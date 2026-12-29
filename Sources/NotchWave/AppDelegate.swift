import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let audioEngine = AudioSpectrumEngine()
    private let nowPlaying = NowPlayingController()
    private let notchController = NotchPanelController()

    private var statusItem: NSStatusItem?
    private var toggleVisibilityItem: NSMenuItem?
    private var audioStatusItem: NSMenuItem?
    private var launchAtLoginItem: NSMenuItem?
    private var settingsController: SettingsWindowController?
    private var isIslandEnabled = true

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenuBar()
        wireControllers()

        nowPlaying.start()
        audioEngine.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        audioEngine.stop()
        nowPlaying.stop()
    }

    private func wireControllers() {
        audioEngine.onSpectrumUpdate = { [weak self] bands, rms, active in
            self?.notchController.updateSpectrum(bands: bands, rms: rms, active: active)
        }

        audioEngine.onWaveformUpdate = { [weak self] samples in
            self?.notchController.updateWaveform(samples: samples)
        }

        audioEngine.onStatusChange = { [weak self] status in
            self?.updateAudioStatusMenu(status)
        }

        nowPlaying.onTrackChange = { [weak self] track in
            self?.notchController.updateTrack(track)
        }

        nowPlaying.onProgressUpdate = { [weak self] pos, dur in
            self?.notchController.updateProgress(position: pos, duration: dur)
        }

        IslandSettings.shared.onChange = { [weak self] in
            guard let self else { return }
            self.audioEngine.emitWaveformSamples = (IslandSettings.shared.visualizerStyle == .oscilloscope)
            self.notchController.applySettings()
        }
        audioEngine.emitWaveformSamples = (IslandSettings.shared.visualizerStyle == .oscilloscope)

        notchController.onPrevious = { [weak self] in self?.nowPlaying.previousTrack() }
        notchController.onPlayPause = { [weak self] in self?.nowPlaying.togglePlayPause() }
        notchController.onNext = { [weak self] in self?.nowPlaying.nextTrack() }
        notchController.onSeek = { [weak self] frac in self?.nowPlaying.seek(toFraction: frac) }
        notchController.onExpandedChanged = { [weak self] expanded in
            self?.nowPlaying.setProgressPollingEnabled(expanded)
        }
    }

    private func setupMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
            button.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "NotchWave")?
                .withSymbolConfiguration(config)
        }

        let menu = NSMenu()

        let titleItem = NSMenuItem(title: "NotchWave", action: nil, keyEquivalent: "")
        titleItem.isEnabled = false
        menu.addItem(titleItem)

        let audioItem = NSMenuItem(title: "Audio Tap: Starting…", action: #selector(handleAudioStatusClick), keyEquivalent: "")
        audioItem.target = self
        menu.addItem(audioItem)
        self.audioStatusItem = audioItem

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let toggleItem = NSMenuItem(title: "Hide Dynamic Island", action: #selector(toggleIslandVisibility), keyEquivalent: "h")
        toggleItem.target = self
        menu.addItem(toggleItem)
        self.toggleVisibilityItem = toggleItem

        let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        menu.addItem(loginItem)
        self.launchAtLoginItem = loginItem

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit NotchWave", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        self.statusItem = item
    }

    private func updateAudioStatusMenu(_ status: AudioSpectrumEngine.TapStatus) {
        switch status {
        case .stopped:
            audioStatusItem?.title = "Audio Tap: Stopped"
        case .running:
            audioStatusItem?.title = "Audio Tap: Listening Live"
        case .permissionDeniedOrUnavailable(let reason):
            audioStatusItem?.title = "Audio Permission Needed (\(reason))"
        }
    }

    @objc private func handleAudioStatusClick() {
        switch audioEngine.status {
        case .permissionDeniedOrUnavailable:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") {
                NSWorkspace.shared.open(url)
            }
        case .stopped:
            audioEngine.start()
        case .running:
            break
        }
    }

    @objc private func openSettings() {
        if settingsController == nil {
            let controller = SettingsWindowController()
            controller.onClose = { [weak self] in
                self?.settingsController = nil
            }
            settingsController = controller
        }
        settingsController?.show()
    }

    @objc private func toggleIslandVisibility() {
        isIslandEnabled.toggle()
        notchController.setEnabled(isIslandEnabled)
        toggleVisibilityItem?.title = isIslandEnabled ? "Hide Dynamic Island" : "Show Dynamic Island"
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
                launchAtLoginItem?.state = .off
            } else {
                try SMAppService.mainApp.register()
                launchAtLoginItem?.state = .on
            }
        } catch {
            launchAtLoginItem?.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        }
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }
}
