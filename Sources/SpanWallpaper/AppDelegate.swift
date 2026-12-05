import AppKit
import SpanWallpaperLib

class AppDelegate: NSObject, NSApplicationDelegate {
    var prefsController: PreferencesController?
    private var statusBarController: StatusBarController?
    private var hasProcessed = false
    private var screenChangeDebounce: DispatchWorkItem?
    private var isReapplying = false
    private var reapplyQueued = false
    private var lastLayoutFingerprint: String?

    var window: NSWindow? { prefsController?.window }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments

        if args.contains("--rotate") {
            // In overlay mode the menu bar app rotates by itself; a --rotate run from an
            // older launch agent file has nothing to do.
            if !DesktopOverlay.isEnabled { handleRotateTick() }
            NSApp.terminate(nil)
            return
        }

        if hasProcessed {
            NSApp.terminate(nil)
            return
        }

        let filePaths = Array(args.dropFirst()).filter { !$0.hasPrefix("-") }

        if !filePaths.isEmpty {
            hasProcessed = true
            let displayMode = AppConfig.load()?.displayMode ?? .span
            for path in filePaths {
                var isDir: ObjCBool = false
                FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
                if isDir.boolValue {
                    RotationManager.shared.start(folderPath: path)
                    DebugLog.record(action: "cli-start-folder", image: path)
                } else {
                    do {
                        try RotationManager.shared.applySingleImage(at: path, displayMode: displayMode)
                        DebugLog.record(action: "cli-apply", image: path)
                    } catch {
                        Log.info("ERROR: \(error)")
                    }
                }
            }
            // The overlay only exists while the app runs, so in overlay mode carry on as the
            // menu bar app instead of exiting.
            if !DesktopOverlay.isEnabled {
                if !RotationManager.shared.isActive {
                    WallpaperSetter.waitForPendingApply(limit: 200)
                    NSApp.terminate(nil)
                }
                return
            }
        }

        // In overlay mode the launch agent starts the app at login and its RunAtLoad also fires
        // when the agent is installed from a running app; a second copy just exits.
        if DesktopOverlay.isEnabled && Self.anotherInstanceIsRunning() {
            Log.info("Another SpanWallpaper is already running; exiting.")
            NSApp.terminate(nil)
            return
        }

        let sbc = StatusBarController()
        sbc.onShowPreferences = { [weak self] in self?.showPreferences() }
        self.statusBarController = sbc

        if filePaths.isEmpty {
            RotationManager.shared.resume()
            // The display count may differ from when the folder was last chosen (e.g. login with
            // the lid open).
            RotationManager.shared.switchFolderIfNeeded(displayCount: NSScreen.screens.count)
        }
        registerDisplayObservers()
        if DesktopOverlay.isEnabled { WallpaperSetter.ensureBlackDesktop() }

        guard !args.contains("--background") else { return }
        showPreferences()
        if !DesktopOverlay.isEnabled { warnAboutSeparateSpaces() }
    }

    private static func anotherInstanceIsRunning() -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        let me = ProcessInfo.processInfo.processIdentifier
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .contains { $0.processIdentifier != me }
    }

    private static let suppressSpacesWarningKey = "suppressSeparateSpacesWarning"

    /// Explains why changes are slow when "Displays have separate Spaces" is on, once per
    /// launch until the user ticks "Don't show again".
    private func warnAboutSeparateSpaces() {
        guard !UserDefaults.standard.bool(forKey: Self.suppressSpacesWarningKey) else { return }
        let alert = NSAlert()
        alert.messageText = "\u{201C}Displays have separate Spaces\u{201D} is on"
        alert.informativeText = """
            SpanWallpaper is setting the macOS wallpaper, which on macOS 27 takes about 40 seconds \
            per change and can briefly show the default wallpaper.

            For instant changes, turn off System Settings \u{2192} Desktop & Dock \u{2192} Mission Control \
            \u{2192} Displays have separate Spaces, then log out and back in.
            """
        alert.alertStyle = .warning
        alert.showsSuppressionButton = true
        alert.runModal()
        if alert.suppressionButton?.state == .on {
            UserDefaults.standard.set(true, forKey: Self.suppressSpacesWarningKey)
        }
    }

    private func handleRotateTick() {
        if WallpaperSetter.consumeSkipMarker() { return }
        guard var config = AppConfig.load(), let folderPath = config.folderPath else { return }

        let displayCount = NSScreen.screens.count
        let effectiveFolderPath: String
        if let folders = config.monitorFolders,
           let override = folders[String(displayCount)],
           !override.isEmpty,
           FileManager.default.fileExists(atPath: override) {
            effectiveFolderPath = override
            if override != folderPath {
                config.folderPath = override
                config.lastImagePath = nil
                config.save()
            }
        } else {
            effectiveFolderPath = folderPath
        }

        let folder = URL(fileURLWithPath: effectiveFolderPath)
        guard FileManager.default.isReadableFile(atPath: folder.path) else {
            Log.info("Folder unavailable: \(folderPath) -- skipping tick")
            return
        }
        FolderImageCache.shared.invalidate()
        let options = ScanOptions(from: config)
        let images = imageFiles(in: folder, options: options)
        guard let next = pickNextImage(from: images, lastUsed: config.lastImagePath, playMode: config.playMode) else { return }
        do {
            try WallpaperSetter.withProcessLock {
                try processImage(at: next.path, displayMode: config.displayMode)
                var updated = config
                updated.lastImagePath = next.path
                updated.save()
                DebugLog.record(action: "launchd-rotate (\(config.playMode.rawValue))", image: next.path)
            }
            WallpaperSetter.clearError()
        } catch {
            Log.info("ERROR: \(error)")
            WallpaperSetter.writeError("\(error)")
        }
        // Each attempt can take ~40 s on macOS 27; allow for the initial send plus resends.
        WallpaperSetter.waitForPendingApply(limit: 200)

        if config.autoClearCache, config.cacheAccessConfirmed, WallpaperCache.hasFDA() {
            let deleted = WallpaperCache.purge(keeping: 10)
            if deleted > 0 {
                Log.info("Purged \(deleted) macOS wallpaper cache files")
            }
        }
    }

    // MARK: - Display change & wake observers

    private var spaceChangeDebounce: DispatchWorkItem?

    private func registerDisplayObservers() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(systemDidWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(activeSpaceChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(volumeDidMount),
            name: NSWorkspace.didMountNotification,
            object: nil
        )
    }

    /// An image source on an external drive may be back (e.g. the dock reconnected), so redraw
    /// the real image in place of the fallback.
    @objc private func volumeDidMount(_ note: Notification) {
        guard DesktopOverlay.isEnabled else { return }
        debouncedReapply(reason: "volume mounted")
    }

    @objc private func activeSpaceChanged(_ note: Notification) {
        // Overlay windows are on every Space already.
        guard !DesktopOverlay.isEnabled else { return }
        spaceChangeDebounce?.cancel()
        let work = DispatchWorkItem {
            let hasApplied = RotationManager.shared.lastAppliedImagePath != nil
            let hasSavedImage = RotationManager.shared.config?.lastImagePath != nil
                || RotationManager.shared.config?.singleImagePath != nil
            guard hasApplied || hasSavedImage else { return }

            if !WallpaperSetter.lastSliceFiles.isEmpty {
                Log.info("Space changed -- apply-only reapply")
                WallpaperSetter.reapplyLastSlices()
                DebugLog.record(action: "space-change (cached slices)",
                                images: WallpaperSetter.lastSliceFiles.values.map(\.path))
            } else {
                Log.info("Space changed -- full reapply")
                RotationManager.shared.reapplyCurrent()
            }
        }
        spaceChangeDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: work)
    }

    @objc private func screenParametersChanged(_ note: Notification) {
        // Keep overlay windows matched to the screens right away; the re-render follows.
        if DesktopOverlay.isEnabled { DesktopOverlay.shared.syncWindows() }
        screenChangeDebounce?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.debouncedReapply(reason: "screen change") }
        screenChangeDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: work)
    }

    @objc private func systemDidWake(_ note: Notification) {
        screenChangeDebounce?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.debouncedReapply(reason: "wake") }
        screenChangeDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: work)
    }

    private func debouncedReapply(reason: String) {
        // Opening a laptop lid can report a transient layout (e.g. one display) before the real
        // one, so a change arriving mid re-apply runs again afterwards instead of being dropped.
        guard !isReapplying else {
            Log.info("Re-apply already in progress, queuing (\(reason))")
            reapplyQueued = true
            return
        }
        guard RotationManager.shared.lastAppliedImagePath != nil else { return }

        if reason == "screen change" {
            if let current = try? ScreenLayout.detect().fingerprint,
               current == lastLayoutFingerprint {
                Log.info("Layout unchanged after \(reason), skipping re-render")
                return
            }
        }

        isReapplying = true
        Log.info("Re-applying wallpaper after \(reason)...")
        if let img = RotationManager.shared.lastAppliedImagePath {
            DebugLog.record(action: "reapply (\(reason))", image: img)
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let displayCount = NSScreen.screens.count
            RotationManager.shared.switchFolderIfNeeded(displayCount: displayCount)
            RotationManager.shared.reapplyCurrent()
            if let fp = try? ScreenLayout.detect().fingerprint {
                DispatchQueue.main.async { [weak self] in
                    self?.lastLayoutFingerprint = fp
                }
            }
            DispatchQueue.main.async { [weak self] in
                // A newly connected screen still has its old system wallpaper underneath.
                if DesktopOverlay.isEnabled { WallpaperSetter.ensureBlackDesktop() }
                self?.isReapplying = false
                self?.prefsController?.syncUI()
                if self?.reapplyQueued == true {
                    self?.reapplyQueued = false
                    self?.debouncedReapply(reason: "queued screen change")
                }
            }
        }
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        hasProcessed = true
        let displayMode = RotationManager.shared.config?.displayMode ?? .span
        for path in filenames {
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
            if isDir.boolValue {
                RotationManager.shared.start(folderPath: path)
                prefsController?.syncUI()
                DebugLog.record(action: "open-folder", image: path)
            } else {
                do {
                    try RotationManager.shared.applySingleImage(at: path, displayMode: displayMode)
                    DebugLog.record(action: "open-image", image: path)
                } catch {
                    if window != nil {
                        showError(error.localizedDescription)
                    } else {
                        Log.info("ERROR: \(error)")
                    }
                }
            }
        }
        sender.reply(toOpenOrPrint: .success)

        if !DesktopOverlay.isEnabled && window == nil && !RotationManager.shared.isActive {
            DispatchQueue.main.async {
                WallpaperSetter.waitForPendingApply(limit: 200)
                NSApp.terminate(nil)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if flag {
            window?.makeKeyAndOrderFront(nil)
        } else {
            showPreferences()
        }
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    // MARK: - Window

    private func showPreferences() {
        let pc = PreferencesController()
        self.prefsController = pc
        pc.window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
