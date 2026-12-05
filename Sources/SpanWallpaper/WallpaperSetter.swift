import AppKit
import ImageIO
import SpanWallpaperLib
import UniformTypeIdentifiers

enum WallpaperSetter {

    private static let queue = DispatchQueue(label: "com.shartman.SpanWallpaper.sliceFiles")
    private static var _lastSliceFiles: [CGDirectDisplayID: URL] = [:]

    static var lastSliceFiles: [CGDirectDisplayID: URL] {
        queue.sync { _lastSliceFiles }
    }

    // MARK: - Span mode apply

    static func apply(sliceFiles: [(slice: ScreenSlice, url: URL)]) {
        var mapping: [CGDirectDisplayID: URL] = [:]
        for (slice, url) in sliceFiles { mapping[slice.displayID] = url }

        queue.sync { _lastSliceFiles = mapping }
        applyToCurrentScreens(snapshot: mapping)
    }

    static func reapplyLastSlices() {
        let snapshot = lastSliceFiles
        guard !snapshot.isEmpty else { return }
        Log.info("Apply-only reapply (\(snapshot.count) cached slices)")
        applyToCurrentScreens(snapshot: snapshot)
    }

    private static func applyToCurrentScreens(snapshot: [CGDirectDisplayID: URL]) {
        let options: [NSWorkspace.DesktopImageOptionKey: Any] = [
            .imageScaling: NSNumber(value: NSImageScaling.scaleAxesIndependently.rawValue),
            .allowClipping: NSNumber(value: true)
        ]
        onMain { submit(targets: snapshot, options: options) }
    }

    // MARK: - Fit/Fill mode apply

    static func applyOriginalToAllScreens(imageURL: URL, mode: DisplayMode) {
        let scaling: NSImageScaling
        let clip: Bool
        switch mode {
        case .fit:
            scaling = .scaleProportionallyUpOrDown
            clip = false
        case .fill:
            scaling = .scaleProportionallyUpOrDown
            clip = true
        case .span:
            return
        }

        let options: [NSWorkspace.DesktopImageOptionKey: Any] = [
            .imageScaling: NSNumber(value: scaling.rawValue),
            .allowClipping: NSNumber(value: clip)
        ]

        onMain {
            var targets: [CGDirectDisplayID: URL] = [:]
            for screen in NSScreen.screens { targets[displayID(of: screen)] = imageURL }
            submit(targets: targets, options: options)
        }
    }

    // MARK: - Black system wallpaper (overlay mode)

    private static let blackURL = AppPaths.supportDir.appendingPathComponent("black.png")

    /// In overlay mode the system wallpaper underneath is plain black, so Mission Control, the
    /// lock screen and any WallpaperAgent fallback show black. Sets every screen that isn't
    /// already black. Main thread only.
    static func ensureBlackDesktop() {
        do {
            try writeBlackImageIfNeeded()
        } catch {
            Log.info("Could not write \(blackURL.lastPathComponent): \(error)")
            return
        }
        var targets: [CGDirectDisplayID: URL] = [:]
        for screen in NSScreen.screens { targets[screen.displayID] = blackURL }
        let options: [NSWorkspace.DesktopImageOptionKey: Any] = [
            .imageScaling: NSNumber(value: NSImageScaling.scaleAxesIndependently.rawValue),
            .allowClipping: NSNumber(value: true)
        ]
        submit(targets: targets, options: options)
    }

    private static func writeBlackImageIfNeeded() throws {
        guard !FileManager.default.fileExists(atPath: blackURL.path) else { return }
        let side = 16
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let dest = CGImageDestinationCreateWithURL(blackURL as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw WallpaperError.writeFailed(blackURL, underlying: CocoaError(.fileWriteUnknown)) }
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        guard let image = ctx.makeImage() else {
            throw WallpaperError.writeFailed(blackURL, underlying: CocoaError(.fileWriteUnknown))
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw WallpaperError.writeFailed(blackURL, underlying: CocoaError(.fileWriteUnknown))
        }
    }

    // MARK: - Confirmed apply
    //
    // On macOS 27, setDesktopImageURL only queues a request to WallpaperAgent and returns.
    // The picture changes ~16 s per screen later, and a request can be dropped silently.
    // We poll desktopImageURL(for:) until every screen reports its target, resend screens
    // that don't confirm, and delete old slice files only once the apply is finished.

    static let stateDidChange = Notification.Name("spanWallpaperApplyStateDidChange")

    private static let confirmTimeout: TimeInterval = 60
    private static let maxResends = 2
    private static let pollInterval: TimeInterval = 0.5

    private struct PendingApply {
        let targets: [CGDirectDisplayID: URL]
        let options: [NSWorkspace.DesktopImageOptionKey: Any]
        var resends: Int
        var deadline: Date
    }

    // Main thread only.
    private static var pending: PendingApply?
    private static var pollTimer: Timer?

    /// True while a submitted apply is waiting for macOS to confirm it. Main thread only.
    static var isApplying: Bool { pending != nil }

    private static func submit(targets: [CGDirectDisplayID: URL],
                               options: [NSWorkspace.DesktopImageOptionKey: Any]) {
        pollTimer?.invalidate()
        pollTimer = nil

        let unconfirmed = send(targets: targets, options: options, skipConfirmed: true)
        guard !unconfirmed.isEmpty else {
            pending = nil
            cleanupTempFiles()
            return
        }

        pending = PendingApply(targets: targets, options: options, resends: 0,
                               deadline: Date().addingTimeInterval(confirmTimeout))
        NotificationCenter.default.post(name: stateDidChange, object: nil)
        pollTimer = Timer.scheduledTimer(withTimeInterval: pollInterval, repeats: true) { _ in poll() }
    }

    /// Sends each target to its screen and returns the display IDs not yet showing their target.
    @discardableResult
    private static func send(targets: [CGDirectDisplayID: URL],
                             options: [NSWorkspace.DesktopImageOptionKey: Any],
                             skipConfirmed: Bool) -> Set<CGDirectDisplayID> {
        var unconfirmed = Set<CGDirectDisplayID>()
        for screen in NSScreen.screens {
            let did = displayID(of: screen)
            guard let url = targets[did] else {
                Log.info("  apply: no target for displayID=\(did), skipping")
                continue
            }
            if skipConfirmed && isShowing(url, on: screen) { continue }
            unconfirmed.insert(did)
            Log.info("  apply displayID=\(did) frame=\(screen.frame) scale=\(screen.backingScaleFactor) -> \(url.lastPathComponent)")
            do {
                try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: options)
            } catch {
                Log.info("  FAILED displayID=\(did): \(error.localizedDescription)")
            }
        }
        return unconfirmed
    }

    private static func poll() {
        guard var current = pending else { return }
        let waiting = current.targets.filter { did, url in
            guard let screen = NSScreen.screens.first(where: { displayID(of: $0) == did }) else { return false }
            return !isShowing(url, on: screen)
        }

        if waiting.isEmpty {
            Log.info("Wallpaper confirmed on \(current.targets.count) screen(s)")
            complete()
            return
        }
        guard Date() >= current.deadline else { return }

        if current.resends < maxResends {
            current.resends += 1
            current.deadline = Date().addingTimeInterval(confirmTimeout)
            pending = current
            Log.info("Wallpaper not confirmed on \(waiting.count) screen(s); resend \(current.resends)/\(maxResends)")
            send(targets: waiting, options: current.options, skipConfirmed: false)
        } else {
            Log.info("Wallpaper still not confirmed on \(waiting.count) screen(s) after \(maxResends) resends; giving up")
            complete()
        }
    }

    private static func complete() {
        pollTimer?.invalidate()
        pollTimer = nil
        pending = nil
        cleanupTempFiles()
        NotificationCenter.default.post(name: stateDidChange, object: nil)
    }

    /// Runs the main run loop until the pending apply finishes or `limit` elapses.
    /// For the launchd tick, which would otherwise exit before the apply is confirmed.
    static func waitForPendingApply(limit: TimeInterval) {
        let end = Date().addingTimeInterval(limit)
        while isApplying && Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(pollInterval))
        }
    }

    private static func isShowing(_ url: URL, on screen: NSScreen) -> Bool {
        guard let shown = NSWorkspace.shared.desktopImageURL(for: screen) else { return false }
        return shown.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path
    }

    private static func displayID(of screen: NSScreen) -> CGDirectDisplayID {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
    }

    // MARK: - Slice cache management

    /// Each display alternates between two fixed slice files, A and B, writing whichever one
    /// the screen isn't showing. The URL still changes on every apply (so WallpaperAgent picks
    /// it up), but the files are never deleted: WallpaperAgent copies the URL into its
    /// SystemDefault and per-Space entries, and a missing file makes it fall back to the
    /// built-in default wallpaper.
    static func nextSliceURL(for screen: NSScreen, displayID: CGDirectDisplayID) -> URL {
        let a = AppPaths.supportDir.appendingPathComponent("A_\(displayID).jpg")
        let b = AppPaths.supportDir.appendingPathComponent("B_\(displayID).jpg")
        return isShowing(a, on: screen) ? b : a
    }

    /// Forgets the cached slices. Slice files are never deleted (see `nextSliceURL`).
    static func clearSliceCache() {
        queue.sync { _lastSliceFiles = [:] }
    }

    /// Temp files this young may be a JPEG still being written by the other process
    /// (UI app vs. launchd tick), so they are left for a later cleanup.
    private static let minCleanupAge: TimeInterval = 120

    /// Removes leftover `writeJPEG` temp files. Slice files, including ones from older builds
    /// with random names, are kept because WallpaperAgent may still reference them.
    static func cleanupTempFiles() {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: AppPaths.supportDir,
                                                      includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let cutoff = Date().addingTimeInterval(-minCleanupAge)
        for url in items {
            guard SliceFileMatch.isTempFile(url.lastPathComponent) else { continue }
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modified, modified > cutoff { continue }
            try? fm.removeItem(at: url)
        }
    }

    // MARK: - Error file

    static func writeError(_ message: String) {
        try? message.data(using: .utf8)?.write(to: AppPaths.errorURL)
    }

    static func clearError() {
        try? FileManager.default.removeItem(at: AppPaths.errorURL)
    }

    static func readError() -> String? {
        try? String(contentsOf: AppPaths.errorURL, encoding: .utf8)
    }

    // MARK: - Skip marker (prevents RunAtLoad tick after fresh install)

    private static let skipMarkerURL: URL = AppPaths.supportDir.appendingPathComponent(".skip-next-tick")

    static func writeSkipMarker() {
        try? Data().write(to: skipMarkerURL)
    }

    static func consumeSkipMarker() -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: skipMarkerURL.path) else { return false }
        try? fm.removeItem(at: skipMarkerURL)
        return true
    }

    // MARK: - Cross-process lock

    private static let lockURL: URL = AppPaths.supportDir.appendingPathComponent(".lock")

    static func withProcessLock<T>(_ body: () throws -> T) throws -> T {
        let fd = open(lockURL.path, O_CREAT | O_RDWR, 0o644)
        guard fd >= 0 else { return try body() }
        defer { close(fd) }
        flock(fd, LOCK_EX)
        defer { flock(fd, LOCK_UN) }
        return try body()
    }
}
