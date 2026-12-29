import AppKit
import Foundation

struct TrackMetadata: Equatable {
    enum Source: String {
        case appleMusic = "Music"
        case spotify = "Spotify"
        case unknown = ""
    }

    var source: Source = .unknown
    var title: String = ""
    var artist: String = ""
    var album: String = ""
    var isPlaying: Bool = false
    var artwork: NSImage? = nil
    var dominantColor: NSColor? = nil
    var position: TimeInterval = 0
    var duration: TimeInterval = 0

    var progress: Double {
        guard duration > 0.1 else { return 0 }
        return min(1.0, max(0.0, position / duration))
    }

    var displaySubtitle: String {
        if !artist.isEmpty && !album.isEmpty {
            return "\(artist) — \(album)"
        }
        return artist.isEmpty ? album : artist
    }
}

/// Observes Apple Music & Spotify via public DistributedNotificationCenter events (zero polling
/// when collapsed), extracts dominant vibrant color from downsampled 96x96 artwork, and polls
/// elapsed/duration *only while the mini player is expanded* for smooth progress bar scrubbing.
@MainActor
final class NowPlayingController {
    private(set) var currentTrack = TrackMetadata()
    var onTrackChange: ((TrackMetadata) -> Void)?
    var onProgressUpdate: ((TimeInterval, TimeInterval) -> Void)?

    private var lastTrackKey = ""
    private var artworkTask: Task<Void, Never>?
    private var progressTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var isProgressPollingEnabled = false

    func start() {
        let dnc = DistributedNotificationCenter.default()

        let musicObs = dnc.addObserver(
            forName: NSNotification.Name("com.apple.Music.playerInfo"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let state = (note.userInfo?["Player State"] as? String) ?? ""
            let title = (note.userInfo?["Name"] as? String) ?? ""
            let artist = (note.userInfo?["Artist"] as? String) ?? ""
            let album = (note.userInfo?["Album"] as? String) ?? ""
            let totalTimeMs = note.userInfo?["Total Time"] as? Double
            MainActor.assumeIsolated {
                self?.handleAppleMusicUpdate(
                    state: state,
                    title: title,
                    artist: artist,
                    album: album,
                    durationSeconds: totalTimeMs.map { $0 / 1000.0 }
                )
            }
        }

        let spotifyObs = dnc.addObserver(
            forName: NSNotification.Name("com.spotify.client.PlaybackStateChanged"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let state = (note.userInfo?["Player State"] as? String) ?? ""
            let title = (note.userInfo?["Name"] as? String) ?? ""
            let artist = (note.userInfo?["Artist"] as? String) ?? ""
            let album = (note.userInfo?["Album"] as? String) ?? ""
            let artworkURLString = note.userInfo?["Artwork URL"] as? String
            let durationMs = note.userInfo?["Duration"] as? Double
            let positionSec = note.userInfo?["Playback Position"] as? Double
            MainActor.assumeIsolated {
                self?.handleSpotifyUpdate(
                    state: state,
                    title: title,
                    artist: artist,
                    album: album,
                    artworkURLString: artworkURLString,
                    durationSeconds: durationMs.map { $0 / 1000.0 },
                    positionSeconds: positionSec
                )
            }
        }

        observers = [musicObs, spotifyObs]
    }

    func stop() {
        setProgressPollingEnabled(false)
        let dnc = DistributedNotificationCenter.default()
        for obs in observers {
            dnc.removeObserver(obs)
        }
        observers.removeAll()
        artworkTask?.cancel()
        artworkTask = nil
    }

    /// Only queries player position when the mini player is actively expanded.
    func setProgressPollingEnabled(_ enabled: Bool) {
        isProgressPollingEnabled = enabled
        progressTimer?.invalidate()
        progressTimer = nil

        guard enabled else { return }
        queryPlaybackProgress()
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.75, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.queryPlaybackProgress()
            }
        }
    }

    func togglePlayPause() {
        runPlayerScript(command: "playpause")
    }

    func nextTrack() {
        runPlayerScript(command: "next track")
    }

    func previousTrack() {
        runPlayerScript(command: "previous track")
    }

    func seek(toFraction fraction: Double) {
        guard currentTrack.duration > 0.1 else { return }
        let target = max(0, min(currentTrack.duration, currentTrack.duration * fraction))
        currentTrack.position = target
        onProgressUpdate?(currentTrack.position, currentTrack.duration)
        runPlayerScript(command: String(format: "set player position to %.2f", target))
    }

    private func handleAppleMusicUpdate(
        state: String,
        title: String,
        artist: String,
        album: String,
        durationSeconds: Double?
    ) {
        let isPlaying = state == "Playing"
        let trackKey = "music|\(title)|\(artist)|\(album)"
        let trackChanged = trackKey != lastTrackKey
        lastTrackKey = trackKey

        currentTrack.source = .appleMusic
        currentTrack.title = title
        currentTrack.artist = artist
        currentTrack.album = album
        currentTrack.isPlaying = isPlaying
        if let durationSeconds, durationSeconds > 0 {
            currentTrack.duration = durationSeconds
        }

        if trackChanged {
            currentTrack.artwork = nil
            currentTrack.dominantColor = nil
            currentTrack.position = 0
            onTrackChange?(currentTrack)
            fetchAppleMusicArtwork(expectedKey: trackKey)
        } else {
            onTrackChange?(currentTrack)
        }
        if isProgressPollingEnabled { queryPlaybackProgress() }
    }

    private func handleSpotifyUpdate(
        state: String,
        title: String,
        artist: String,
        album: String,
        artworkURLString: String?,
        durationSeconds: Double?,
        positionSeconds: Double?
    ) {
        let isPlaying = state == "Playing"
        let trackKey = "spotify|\(title)|\(artist)|\(album)"
        let trackChanged = trackKey != lastTrackKey
        lastTrackKey = trackKey

        currentTrack.source = .spotify
        currentTrack.title = title
        currentTrack.artist = artist
        currentTrack.album = album
        currentTrack.isPlaying = isPlaying
        if let durationSeconds, durationSeconds > 0 {
            currentTrack.duration = durationSeconds
        }
        if let positionSeconds, positionSeconds >= 0 {
            currentTrack.position = positionSeconds
        }

        if trackChanged {
            currentTrack.artwork = nil
            currentTrack.dominantColor = nil
            onTrackChange?(currentTrack)
            if let urlStr = artworkURLString, let url = URL(string: urlStr) {
                fetchRemoteArtwork(from: url, expectedKey: trackKey)
            } else {
                fetchSpotifyArtworkURLViaScript(expectedKey: trackKey)
            }
        } else {
            onTrackChange?(currentTrack)
        }
        if isProgressPollingEnabled { queryPlaybackProgress() }
    }

    private func queryPlaybackProgress() {
        let source = currentTrack.source
        let appName: String
        switch source {
        case .appleMusic:
            appName = "Music"
        case .spotify:
            appName = "Spotify"
        case .unknown:
            if isAppRunning(bundleID: "com.spotify.client") {
                appName = "Spotify"
            } else if isAppRunning(bundleID: "com.apple.Music") {
                appName = "Music"
            } else {
                return
            }
        }

        let isSpotify = (appName == "Spotify")
        let script = isSpotify
            ? """
              tell application "Spotify"
                  if player state is playing or player state is paused then
                      return (player position as string) & "|" & ((duration of current track / 1000.0) as string)
                  end if
              end tell
              """
            : """
              tell application "Music"
                  if player state is playing or player state is paused then
                      return (player position as string) & "|" & (duration of current track as string)
                  end if
              end tell
              """

        Task { [weak self] in
            let output: String? = await Task.detached(priority: .utility) {
                Self.runOsascriptOutput(script)?.trimmingCharacters(in: .whitespacesAndNewlines)
            }.value
            guard let self, let output, !output.isEmpty else { return }
            let parts = output.split(separator: "|")
            guard parts.count == 2,
                  let pos = Double(parts[0].trimmingCharacters(in: .whitespaces)),
                  let dur = Double(parts[1].trimmingCharacters(in: .whitespaces)),
                  dur > 0 else { return }
            self.currentTrack.position = pos
            self.currentTrack.duration = dur
            self.onProgressUpdate?(pos, dur)
        }
    }

    private func fetchRemoteArtwork(from url: URL, expectedKey: String) {
        artworkTask?.cancel()
        artworkTask = Task { [weak self] in
            let imageData: Data? = await Task.detached(priority: .utility) {
                // Ephemeral session with zero cache avoids keeping URLSession.shared pools resident.
                let config = URLSessionConfiguration.ephemeral
                config.urlCache = nil
                config.httpCookieStorage = nil
                config.urlCredentialStorage = nil
                config.requestCachePolicy = .reloadIgnoringLocalCacheData
                let session = URLSession(configuration: config)
                defer { session.finishTasksAndInvalidate() }
                guard let (data, _) = try? await session.data(from: url) else { return nil }
                return data
            }.value
            guard let self, let imageData,
                  let image = Self.downsampleImage(data: imageData, maxDimension: 96),
                  self.lastTrackKey == expectedKey else { return }
            self.currentTrack.artwork = image
            self.currentTrack.dominantColor = DominantColorExtractor.extractVibrantColor(from: image)
            self.onTrackChange?(self.currentTrack)
        }
    }

    private func fetchSpotifyArtworkURLViaScript(expectedKey: String) {
        artworkTask?.cancel()
        artworkTask = Task { [weak self] in
            let urlStr: String? = await Task.detached(priority: .utility) {
                let script = #"tell application "Spotify" to artwork url of current track"#
                return Self.runOsascriptOutput(script)?.trimmingCharacters(in: .whitespacesAndNewlines)
            }.value
            guard let self, let urlStr, let url = URL(string: urlStr),
                  self.lastTrackKey == expectedKey else { return }
            self.fetchRemoteArtwork(from: url, expectedKey: expectedKey)
        }
    }

    private func fetchAppleMusicArtwork(expectedKey: String) {
        artworkTask?.cancel()
        artworkTask = Task { [weak self] in
            let imageData: Data? = await Task.detached(priority: .utility) {
                let tmpPath = NSTemporaryDirectory() + "notchwave_art.data"
                let script = """
                tell application "Music"
                    if (count of artworks of current track) > 0 then
                        set artData to raw data of artwork 1 of current track
                        set f to open for access POSIX file "\(tmpPath)" with write permission
                        set eof f to 0
                        write artData to f
                        close access f
                        return "ok"
                    end if
                end tell
                return "none"
                """
                guard Self.runOsascriptOutput(script)?.trimmingCharacters(in: .whitespacesAndNewlines) == "ok" else {
                    return nil
                }
                let url = URL(fileURLWithPath: tmpPath)
                defer { try? FileManager.default.removeItem(at: url) }
                return try? Data(contentsOf: url)
            }.value
            guard let self, let imageData,
                  let image = Self.downsampleImage(data: imageData, maxDimension: 96),
                  self.lastTrackKey == expectedKey else { return }
            self.currentTrack.artwork = image
            self.currentTrack.dominantColor = DominantColorExtractor.extractVibrantColor(from: image)
            self.onTrackChange?(self.currentTrack)
        }
    }

    private func runPlayerScript(command: String) {
        let appName: String
        switch currentTrack.source {
        case .appleMusic:
            appName = "Music"
        case .spotify:
            appName = "Spotify"
        case .unknown:
            if isAppRunning(bundleID: "com.spotify.client") {
                appName = "Spotify"
            } else if isAppRunning(bundleID: "com.apple.Music") {
                appName = "Music"
            } else {
                return
            }
        }

        let script = "tell application \"\(appName)\" to \(command)"
        Task.detached(priority: .userInitiated) {
            _ = Self.runOsascriptOutput(script)
        }
    }

    private func isAppRunning(bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    nonisolated private static func runOsascriptOutput(_ script: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]

        let outPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }

    nonisolated private static func downsampleImage(data: Data, maxDimension: CGFloat) -> NSImage? {
        guard let source = NSImage(data: data) else { return nil }
        let targetSize = NSSize(width: maxDimension, height: maxDimension)
        let resized = NSImage(size: targetSize)
        resized.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        source.draw(
            in: NSRect(origin: .zero, size: targetSize),
            from: NSRect(origin: .zero, size: source.size),
            operation: .copy,
            fraction: 1.0
        )
        resized.unlockFocus()
        return resized
    }
}
