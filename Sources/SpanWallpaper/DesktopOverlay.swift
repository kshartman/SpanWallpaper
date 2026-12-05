import AppKit
import SpanWallpaperLib

/// Draws the wallpaper in borderless desktop-level windows, one per screen, above the system
/// wallpaper and below the desktop icons. Swapping an image is instant; WallpaperAgent is not
/// involved (on macOS 27 it takes ~16 s per screen and sometimes shows the default instead).
/// Instance methods are main thread only.
final class DesktopOverlay {
    static let shared = DesktopOverlay()

    /// True when "Displays have separate Spaces" is off (`com.apple.spaces` `spans-displays` = 1).
    /// Only then is the overlay used; otherwise the app sets the system wallpaper as before.
    /// Read once at launch: the setting only takes effect after logging out.
    static let isEnabled: Bool =
        UserDefaults(suiteName: "com.apple.spaces")?.bool(forKey: "spans-displays") ?? false

    /// Renders `inputURL` for the current screens and shows it. Safe to call off the main thread.
    static func render(_ inputURL: URL, displayMode: DisplayMode) throws {
        let source = try ImagePipeline.loadCGImage(from: inputURL)
        switch displayMode {
        case .span:
            let layout = try ScreenLayout.detect()
            let canvas = layout.canvasPointSize
            let fillRect = ImageMath.sourceFillRect(
                sourceSize: CGSize(width: source.width, height: source.height), canvas: canvas)
            var slices: [CGDirectDisplayID: CGImage] = [:]
            for slice in layout.slices {
                slices[slice.displayID] = try ImagePipeline.renderSlice(
                    source: source, sourceFillRect: fillRect, canvasPoints: canvas, slice: slice)
            }
            onMain { shared.show(slices, gravity: .resize) }
        case .fit, .fill:
            let gravity: CALayerContentsGravity = displayMode == .fit ? .resizeAspect : .resizeAspectFill
            onMain {
                var images: [CGDirectDisplayID: CGImage] = [:]
                for screen in NSScreen.screens { images[screen.displayID] = source }
                shared.show(images, gravity: gravity)
            }
        }
    }

    // MARK: - Offline (fallback) images

    /// User-picked images, one per layout key ("1", "2", "3", "3w"; see `DisplayLayout`), copied
    /// into the app's own folder as `<key>-<original name>` and shown when the image source
    /// (e.g. an external SSD behind a Thunderbolt dock) is unavailable.
    static let fallbackDir = AppPaths.supportDir.appendingPathComponent("offline", isDirectory: true)

    private static func fallbackURLs() -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(
            at: fallbackDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return items
            .filter { imageExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// The offline image picked for layout `key`, if any.
    static func fallbackURL(forKey key: String) -> URL? {
        fallbackURLs().first { $0.lastPathComponent.hasPrefix("\(key)-") }
    }

    /// The name the user picked, without the `<key>-` prefix.
    static func originalName(of fallback: URL) -> String {
        let name = fallback.lastPathComponent
        guard let dash = name.firstIndex(of: "-") else { return name }
        return String(name[name.index(after: dash)...])
    }

    /// Replaces the offline image for layout `key` with a copy of `source`, or removes it when
    /// `source` is nil. The copy is made before the old image is removed.
    static func setFallback(_ source: URL?, forKey key: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: fallbackDir, withIntermediateDirectories: true)
        var temp: URL?
        if let source {
            let staged = fallbackDir.appendingPathComponent(".\(UUID().uuidString).tmp")
            try fm.copyItem(at: source, to: staged)
            temp = staged
        }
        do {
            if let old = fallbackURL(forKey: key) {
                try fm.removeItem(at: old)
            }
            if let temp, let source {
                let name = "\(key)-\(source.lastPathComponent)"
                try fm.moveItem(at: temp, to: fallbackDir.appendingPathComponent(name))
            }
        } catch {
            if let temp { try? fm.removeItem(at: temp) }
            throw error
        }
    }

    /// Shows the offline image for the current screens (see `bestFallback`), or plain black.
    /// Does not touch the rotation state. Safe to call off the main thread; no-op in legacy mode.
    static func showFallback(displayMode: DisplayMode) {
        guard isEnabled else { return }
        if let fallback = bestFallback() {
            do {
                try render(fallback, displayMode: displayMode)
                Log.info("Source unavailable; showing offline image \(fallback.lastPathComponent).")
                return
            } catch {
                Log.info("Could not show offline image: \(error)")
            }
        }
        onMain { shared.show([:], gravity: .resize) }
    }

    /// The pick for the current layout ("3w", then "3" for three screens in a row), whatever its
    /// shape. Without one, another pick only if its aspect ratio is close to the current screens';
    /// otherwise nil (black).
    private static func bestFallback() -> URL? {
        let layout = ScreenLayout.current()
        for key in DisplayLayout.keys(displayCount: layout.displayCount, canvas: layout.canvas) {
            if let exact = fallbackURL(forKey: key) { return exact }
        }
        let canvas = layout.canvas
        let candidates = fallbackURLs()
        let sizes = candidates.map { url -> CGSize in
            guard let d = imageDimensions(at: url) else { return .zero }
            return CGSize(width: d.width, height: d.height)
        }
        return ImageMath.bestAspectMatch(sizes, canvas: canvas).map { candidates[$0] }
    }

    private var windows: [CGDirectDisplayID: NSWindow] = [:]

    /// Shows one image per display. `gravity` controls how each image fits its window:
    /// `.resize` for pre-cut span slices, `.resizeAspect` for Fit, `.resizeAspectFill` for Fill.
    func show(_ images: [CGDirectDisplayID: CGImage], gravity: CALayerContentsGravity) {
        syncWindows()
        for (did, window) in windows {
            guard let layer = window.contentView?.layer else { continue }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.contentsGravity = gravity
            layer.contents = images[did]
            CATransaction.commit()
        }
    }

    /// Creates windows for new screens, moves existing ones, and closes windows for screens
    /// that are gone. Windows are reused rather than recreated.
    func syncWindows() {
        var current = Set<CGDirectDisplayID>()
        for screen in NSScreen.screens {
            let did = screen.displayID
            current.insert(did)
            if let window = windows[did] {
                window.setFrame(screen.frame, display: true)
            } else {
                windows[did] = makeWindow(for: screen)
            }
        }
        for (did, window) in windows where !current.contains(did) {
            window.orderOut(nil)
            windows[did] = nil
        }
    }

    private func makeWindow(for screen: NSScreen) -> NSWindow {
        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.setFrame(screen.frame, display: false)
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.ignoresMouseEvents = true
        window.isOpaque = true
        window.hasShadow = false
        window.backgroundColor = .black
        window.animationBehavior = .none
        window.isReleasedWhenClosed = false

        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.black.cgColor
        view.autoresizingMask = [.width, .height]
        window.contentView = view
        window.orderFront(nil)
        return window
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
    }
}
