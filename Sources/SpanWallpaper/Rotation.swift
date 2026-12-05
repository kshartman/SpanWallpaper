import Foundation
import SpanWallpaperLib

// MARK: - Folder Image Cache

final class FolderImageCache {
    static let shared = FolderImageCache()
    private var cachedPath: String?
    private var cachedOptions: ScanOptions?
    private var cachedFiles: [URL] = []

    func imageFiles(in folderURL: URL, options: ScanOptions) -> [URL] {
        let path = folderURL.path
        if path == cachedPath && options == cachedOptions { return cachedFiles }
        cachedFiles = scanImages(in: folderURL, options: options)
        cachedPath = path
        cachedOptions = options
        return cachedFiles
    }

    func invalidate() {
        cachedPath = nil
        cachedOptions = nil
        cachedFiles = []
    }
}

func imageFiles(in folderURL: URL, options: ScanOptions = ScanOptions()) -> [URL] {
    FolderImageCache.shared.imageFiles(in: folderURL, options: options)
}

// MARK: - Rotation Manager

class RotationManager {
    static let shared = RotationManager()

    private var timer: Timer?
    var config: AppConfig?
    var lastAppliedImagePath: String?

    private var shuffledQueue: [URL] = []
    private var shuffleIndex = 0

    var isActive: Bool { config?.folderPath != nil }

    var folderName: String? {
        guard let path = config?.folderPath else { return nil }
        return (path as NSString).lastPathComponent
    }

    func scanOptions() -> ScanOptions {
        guard let config = config else { return ScanOptions() }
        return ScanOptions(from: config)
    }

    func start(folderPath: String, intervalSeconds: Int? = nil,
              displayMode: DisplayMode? = nil, playMode: PlayMode? = nil) {
        timer?.invalidate()
        timer = nil
        if !DesktopOverlay.isEnabled { uninstallLaunchAgent() }

        if config == nil { config = AppConfig.load() ?? AppConfig() }
        config?.folderPath = folderPath
        config?.singleImagePath = nil
        if let interval = intervalSeconds {
            config?.intervalSeconds = interval
        }
        if let mode = displayMode {
            config?.displayMode = mode
        }
        if let play = playMode {
            config?.playMode = play
        }
        config?.save()

        resetShuffle()
        applyNext()
        if !DesktopOverlay.isEnabled { WallpaperSetter.writeSkipMarker() }
        installLaunchAgent()
        scheduleTimer()
        Log.info("Rotation started: \(folderPath), interval \(config?.intervalSeconds ?? AppConfig.defaultInterval)s")
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        shuffledQueue = []
        shuffleIndex = 0

        if config?.folderPath != nil {
            uninstallLaunchAgent()
        }
        config?.folderPath = nil
        config?.lastImagePath = nil
        lastAppliedImagePath = nil
        config?.save()
        Log.info("Rotation stopped.")
    }

    func applyNext() {
        guard let config = config, let folderPath = config.folderPath else { return }
        let folder = URL(fileURLWithPath: folderPath)

        guard FileManager.default.isReadableFile(atPath: folder.path) else {
            Log.info("Folder unavailable: \(folderPath) -- skipping tick")
            // Re-render the fallback so screens connected since the last image aren't blank.
            DesktopOverlay.showFallback(displayMode: config.displayMode)
            return
        }

        FolderImageCache.shared.invalidate()
        let options = scanOptions()
        let images = imageFiles(in: folder, options: options)
        guard !images.isEmpty else {
            Log.info("No images in \(folderPath)")
            return
        }

        let next: URL?
        switch config.playMode {
        case .sequential:
            next = pickNextImage(from: images, lastUsed: config.lastImagePath, playMode: .sequential)
        case .shuffle:
            next = nextShuffled(from: images)
        }

        guard let nextImage = next else {
            Log.info("No images in \(folderPath)")
            return
        }

        do {
            try WallpaperSetter.withProcessLock {
                try processImage(at: nextImage.path, displayMode: config.displayMode)
                lastAppliedImagePath = nextImage.path
                self.config?.lastImagePath = nextImage.path
                self.config?.save()
                DebugLog.record(action: "next (\(config.playMode.rawValue))", image: nextImage.path)
            }
        } catch {
            Log.info("Rotation error: \(error)")
        }
    }

    func applyPrevious() {
        guard let config = config, config.playMode == .sequential,
              let folderPath = config.folderPath else { return }
        let folder = URL(fileURLWithPath: folderPath)
        guard FileManager.default.isReadableFile(atPath: folder.path) else { return }

        FolderImageCache.shared.invalidate()
        let options = scanOptions()
        let images = imageFiles(in: folder, options: options)
        guard let prev = pickPreviousImage(from: images, lastUsed: config.lastImagePath) else { return }

        do {
            try WallpaperSetter.withProcessLock {
                try processImage(at: prev.path, displayMode: config.displayMode)
                lastAppliedImagePath = prev.path
                self.config?.lastImagePath = prev.path
                self.config?.save()
                DebugLog.record(action: "previous", image: prev.path)
            }
        } catch {
            Log.info("Previous error: \(error)")
        }
    }

    func reapplyCurrent() {
        if let path = lastAppliedImagePath ?? config?.lastImagePath {
            guard FileManager.default.fileExists(atPath: path) else {
                Log.info("Last image no longer exists: \(path)")
                DesktopOverlay.showFallback(displayMode: config?.displayMode ?? .span)
                return
            }
            do {
                try WallpaperSetter.withProcessLock {
                    try processImage(at: path, displayMode: config?.displayMode ?? .span)
                }
                Log.info("Re-applied current wallpaper.")
                DebugLog.record(action: "reapply", image: path)
            } catch {
                Log.info("Re-apply error: \(error)")
            }
        }
    }

    func retireCurrent() {
        guard isActive, let config = config, let folderPath = config.folderPath else { return }
        guard let currentPath = lastAppliedImagePath ?? config.lastImagePath else { return }
        let imageURL = URL(fileURLWithPath: currentPath)

        let folder = URL(fileURLWithPath: folderPath)
        FolderImageCache.shared.invalidate()
        let images = imageFiles(in: folder, options: scanOptions())
        let successor = pickNextImage(from: images, lastUsed: currentPath, playMode: config.playMode)

        let retiredDir = imageURL.deletingLastPathComponent()
            .appendingPathComponent("retired", isDirectory: true)

        let fm = FileManager.default
        do {
            try fm.createDirectory(at: retiredDir, withIntermediateDirectories: true)
            var dest = retiredDir.appendingPathComponent(imageURL.lastPathComponent)
            if fm.fileExists(atPath: dest.path) {
                let stem = imageURL.deletingPathExtension().lastPathComponent
                let ext = imageURL.pathExtension
                var counter = 1
                repeat {
                    let name = ext.isEmpty ? "\(stem) (\(counter))" : "\(stem) (\(counter)).\(ext)"
                    dest = retiredDir.appendingPathComponent(name)
                    counter += 1
                } while fm.fileExists(atPath: dest.path)
            }
            try fm.moveItem(at: imageURL, to: dest)
            Log.info("Retired: \(imageURL.lastPathComponent) -> retired/\(dest.lastPathComponent)")
            DebugLog.record(action: "retire", image: imageURL.path)
        } catch {
            Log.info("Retire failed: \(error)")
            return
        }

        FolderImageCache.shared.invalidate()
        resetShuffle()

        guard let nextImage = successor else { return }
        do {
            try WallpaperSetter.withProcessLock {
                try processImage(at: nextImage.path, displayMode: config.displayMode)
                lastAppliedImagePath = nextImage.path
                self.config?.lastImagePath = nextImage.path
                self.config?.save()
                DebugLog.record(action: "next (\(config.playMode.rawValue))", image: nextImage.path)
            }
        } catch {
            Log.info("Rotation error after retire: \(error)")
        }
    }

    func resume() {
        guard let saved = AppConfig.load() else { return }
        config = saved

        if let folderPath = saved.folderPath {
            // A missing folder (e.g. an external drive not mounted yet at login) keeps rotation
            // configured; ticks skip until it is back, and the overlay shows the fallback image.
            if !FileManager.default.fileExists(atPath: folderPath) {
                Log.info("Rotation folder unavailable at launch: \(folderPath)")
            }
            lastAppliedImagePath = saved.lastImagePath
            scheduleTimer()
            Log.info("Resumed rotation: \(folderPath)")
            if let last = saved.lastImagePath {
                DebugLog.record(action: "resume-rotation", image: last)
            }
            // The overlay starts empty; draw the current image. Also replaces an older
            // --rotate agent file with the overlay-mode one.
            if DesktopOverlay.isEnabled {
                reapplyCurrent()
                installLaunchAgent()
            }
        } else if let singlePath = saved.singleImagePath {
            guard FileManager.default.fileExists(atPath: singlePath) else {
                DesktopOverlay.showFallback(displayMode: saved.displayMode)
                if DesktopOverlay.isEnabled { installLaunchAgent() }
                return
            }
            do {
                try processImage(at: singlePath, displayMode: saved.displayMode)
                lastAppliedImagePath = singlePath
                Log.info("Reapplied single image: \(singlePath)")
                DebugLog.record(action: "resume-single", image: singlePath)
            } catch {
                Log.info("Reapply error: \(error)")
            }
            if DesktopOverlay.isEnabled { installLaunchAgent() }
        }
    }


    // MARK: - Per-layout folder switching

    /// Switches to the folder set for the current layout (display count, or "3 wide").
    func switchFolderIfNeeded() {
        let layout = ScreenLayout.current()
        guard let config = config,
              let folder = DisplayLayout.value(in: config.monitorFolders,
                                               displayCount: layout.displayCount, canvas: layout.canvas),
              folder != config.folderPath,
              FileManager.default.fileExists(atPath: folder) else { return }

        Log.info("Display layout changed (\(layout.displayCount) screens), switching to: \(folder)")
        DebugLog.record(action: "display-switch (count=\(layout.displayCount))", image: folder)
        self.config?.folderPath = folder
        self.config?.lastImagePath = nil
        self.config?.save()
        FolderImageCache.shared.invalidate()
        resetShuffle()
        applyNext()

        // The legacy agent's --rotate run picks the folder itself; the overlay-mode agent only
        // keeps the app running, so it doesn't need reinstalling.
        if isActive && !DesktopOverlay.isEnabled {
            WallpaperSetter.writeSkipMarker()
            uninstallLaunchAgent()
            installLaunchAgent()
        }
    }

    // MARK: - Single image

    /// Stops rotation and shows one image, remembering it so it comes back after a relaunch.
    func applySingleImage(at path: String, displayMode: DisplayMode) throws {
        stop()
        try processImage(at: path, displayMode: displayMode)
        if config == nil { config = AppConfig.load() ?? AppConfig() }
        config?.singleImagePath = path
        config?.folderPath = nil
        config?.save()
        // The overlay needs the app running after login to show the image.
        if DesktopOverlay.isEnabled { installLaunchAgent() }
    }

    // MARK: - Shuffle

    func resetShuffle() {
        shuffledQueue = []
        shuffleIndex = 0
    }

    private func nextShuffled(from images: [URL]) -> URL? {
        guard !images.isEmpty else { return nil }
        if shuffledQueue.isEmpty || shuffleIndex >= shuffledQueue.count {
            shuffledQueue = images.shuffled()
            shuffleIndex = 0
        }
        let result = shuffledQueue[shuffleIndex]
        shuffleIndex += 1
        return result
    }

    // MARK: - Timer

    private func scheduleTimer() {
        timer?.invalidate()
        guard let config = config else { return }
        timer = Timer.scheduledTimer(withTimeInterval: TimeInterval(config.intervalSeconds), repeats: true) { [weak self] _ in
            self?.applyNext()
        }
    }

    // MARK: - LaunchAgent

    private var launchAgentURL: URL {
        let lib = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        try? FileManager.default.createDirectory(at: lib, withIntermediateDirectories: true)
        return lib.appendingPathComponent("com.shartman.SpanWallpaper.plist")
    }

    private var appBinaryPath: String {
        Bundle.main.executablePath ?? "/Applications/SpanWallpaper.app/Contents/MacOS/SpanWallpaper"
    }

    private static func xmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
         .replacingOccurrences(of: "<", with: "&lt;")
         .replacingOccurrences(of: ">", with: "&gt;")
         .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static let launchAgentLabel = "com.shartman.SpanWallpaper"

    /// True when this process was started by our launch agent. `launchctl bootout` would kill
    /// it, so the agent file is only rewritten and takes effect at the next login.
    private var isLaunchAgentProcess: Bool {
        ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == RotationManager.launchAgentLabel
    }

    /// Legacy mode: run `--rotate` every interval. Overlay mode: launch the menu bar app at login
    /// without its window, and relaunch it if it crashes (not when the user quits it).
    private func launchAgentJob(binaryXML: String, intervalSeconds: Int) -> String {
        if DesktopOverlay.isEnabled {
            return """
                <key>ProgramArguments</key>
                <array>
                    <string>\(binaryXML)</string>
                    <string>--background</string>
                </array>
                <key>RunAtLoad</key>
                <true/>
                <key>KeepAlive</key>
                <dict>
                    <key>SuccessfulExit</key>
                    <false/>
                </dict>
            """
        }
        return """
                <key>ProgramArguments</key>
                <array>
                    <string>\(binaryXML)</string>
                    <string>--rotate</string>
                </array>
                <key>StartInterval</key>
                <integer>\(intervalSeconds)</integer>
                <key>RunAtLoad</key>
                <true/>
            """
    }

    private func installLaunchAgent() {
        guard let config = config else { return }
        let binaryXML = RotationManager.xmlEscape(appBinaryPath)
        var envBlock = ""
        if let customDir = ProcessInfo.processInfo.environment["SPAN_WALLPAPER_DIR"] {
            let escaped = RotationManager.xmlEscape(customDir)
            envBlock = """

                <key>EnvironmentVariables</key>
                <dict>
                    <key>SPAN_WALLPAPER_DIR</key>
                    <string>\(escaped)</string>
                </dict>
            """
        }
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
          "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(RotationManager.launchAgentLabel)</string>
        \(launchAgentJob(binaryXML: binaryXML, intervalSeconds: config.intervalSeconds))
            <key>StandardErrorPath</key>
            <string>/tmp/SpanWallpaper.log</string>\(envBlock)
        </dict>
        </plist>
        """

        // The overlay-mode job doesn't depend on folder or interval; leave it alone if unchanged.
        if DesktopOverlay.isEnabled,
           (try? String(contentsOf: launchAgentURL, encoding: .utf8)) == plist {
            return
        }

        let reload = !isLaunchAgentProcess
        if reload { runLaunchctl("bootout") }
        try? plist.write(to: launchAgentURL, atomically: true, encoding: .utf8)
        if reload { runLaunchctl("bootstrap") }
        Log.info("LaunchAgent installed: \(RotationManager.launchAgentLabel)\(reload ? "" : " (takes effect at next login)")")
    }

    private func uninstallLaunchAgent() {
        if !isLaunchAgentProcess { runLaunchctl("bootout") }
        try? FileManager.default.removeItem(at: launchAgentURL)
        Log.info("LaunchAgent removed.")
    }

    private func runLaunchctl(_ verb: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        proc.arguments = [verb, "gui/\(getuid())", launchAgentURL.path]
        try? proc.run()
        proc.waitUntilExit()
    }
}
