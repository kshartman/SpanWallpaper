import AppKit
import SpanWallpaperLib

/// The preferences window: image/folder selection, rotation settings, theme, the collapsible
/// sections (Filters, Cache, Displays, Debug) and the action/status rows.
class PreferencesController: NSObject {
    let window: NSWindow
    private let dropZone = DropZoneView(frame: .zero)
    private let pathLabel = NSTextField(labelWithString: "No selection")
    private let browseButton = NSButton(title: "Choose...", target: nil, action: nil)
    private let intervalPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let intervalLabel = NSTextField(labelWithString: "Rotate:")
    private let playModePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let playModeLabel = NSTextField(labelWithString: "Order:")
    private let displayModePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let displayModeLabel = NSTextField(labelWithString: "Display:")
    private let appearanceLabel = NSTextField(labelWithString: "Theme:")
    private let appearanceSegment = NSSegmentedControl(labels: ["System", "Dark", "Light"], trackingMode: .selectOne, target: nil, action: nil)
    private let applyButton = NSButton(title: "Apply", target: nil, action: nil)
    private let nextButton = NSButton(title: "Next", target: nil, action: nil)
    private let backButton = NSButton(title: "Back", target: nil, action: nil)
    private let retireButton = NSButton(title: "Retire", target: nil, action: nil)
    private let stopButton = NSButton(title: "Stop Rotation", target: nil, action: nil)
    private let statusLabel = NSTextField(labelWithString: "")
    private let applySpinner = NSProgressIndicator()
    private let separator = NSBox()

    private let filters = FiltersSection()
    private let cache = CacheSection()
    private let displays = DisplaysSection()
    #if DEBUG_UI
    private let debug = DebugSection()
    #endif

    private var statusLeadingPlain: NSLayoutConstraint!
    private var statusLeadingSpinner: NSLayoutConstraint!
    private var selectedPath: String?
    private var selectedIsFolder = false

    override init() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 420),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        super.init()

        window.title = "SpanWallpaper"
        window.center()
        window.isReleasedWhenClosed = false

        let content = window.contentView!
        content.wantsLayer = true

        for v: NSView in [dropZone, pathLabel, browseButton, intervalLabel,
                          intervalPopup, playModeLabel, playModePopup,
                          displayModeLabel, displayModePopup,
                          appearanceLabel, appearanceSegment,
                          applyButton, nextButton, backButton, retireButton, stopButton,
                          statusLabel, applySpinner, separator] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }

        setupDropZone()
        setupPathRow()
        separator.boxType = .separator
        setupIntervalRow()
        setupDisplayRow()
        setupAppearanceRow()
        setupActionRow()
        setupStatusRow()
        filters.onChange = { [weak self] in self?.syncUI() }
        layoutConstraints()

        NotificationCenter.default.addObserver(self, selector: #selector(externalSyncUI),
                                               name: .spanWallpaperSyncUI, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(externalSyncUI),
                                               name: WallpaperSetter.stateDidChange, object: nil)
        syncUI()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func externalSyncUI() {
        syncUI()
    }

    private func setupDropZone() {
        dropZone.onDrop = { [weak self] url in self?.handleFile(url) }
    }

    private func setupPathRow() {
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.textColor = .secondaryLabelColor
        pathLabel.font = NSFont.systemFont(ofSize: 12)
        pathLabel.maximumNumberOfLines = 1

        browseButton.target = self
        browseButton.action = #selector(browseTapped)
        browseButton.bezelStyle = .rounded
        browseButton.controlSize = .regular
    }

    private func setupIntervalRow() {
        intervalLabel.textColor = .secondaryLabelColor
        intervalLabel.font = NSFont.systemFont(ofSize: 13)

        intervalPopup.removeAllItems()
        for preset in IntervalPreset.all {
            intervalPopup.addItem(withTitle: preset.title)
        }
        let savedInterval = RotationManager.shared.config?.intervalSeconds ?? AppConfig.defaultInterval
        intervalPopup.selectItem(at: IntervalPreset.indexForSeconds(savedInterval))

        playModeLabel.textColor = .secondaryLabelColor
        playModeLabel.font = NSFont.systemFont(ofSize: 13)

        playModePopup.removeAllItems()
        playModePopup.addItem(withTitle: "Shuffle")
        playModePopup.addItem(withTitle: "Sequential")
        let savedMode = RotationManager.shared.config?.playMode ?? .shuffle
        playModePopup.selectItem(at: savedMode == .shuffle ? 0 : 1)
        playModePopup.target = self
        playModePopup.action = #selector(playModeChanged)
    }

    private func setupDisplayRow() {
        displayModeLabel.textColor = .secondaryLabelColor
        displayModeLabel.font = NSFont.systemFont(ofSize: 13)

        displayModePopup.removeAllItems()
        displayModePopup.addItem(withTitle: "Span (all monitors)")
        displayModePopup.addItem(withTitle: "Fit (letterbox)")
        displayModePopup.addItem(withTitle: "Fill (crop)")
        selectDisplayMode(RotationManager.shared.config?.displayMode ?? .span)
        displayModePopup.target = self
        displayModePopup.action = #selector(displayModeChanged)
    }

    private func setupAppearanceRow() {
        appearanceLabel.textColor = .secondaryLabelColor
        appearanceLabel.font = NSFont.systemFont(ofSize: 13)

        let mode = (RotationManager.shared.config ?? AppConfig()).appearanceMode
        selectAppearance(mode)
        appearanceSegment.target = self
        appearanceSegment.action = #selector(appearanceChanged)
        applyAppearance(mode)
    }

    private func selectDisplayMode(_ mode: DisplayMode) {
        switch mode {
        case .span: displayModePopup.selectItem(at: 0)
        case .fit: displayModePopup.selectItem(at: 1)
        case .fill: displayModePopup.selectItem(at: 2)
        }
    }

    private func selectAppearance(_ mode: AppearanceMode) {
        switch mode {
        case .system: appearanceSegment.selectedSegment = 0
        case .dark: appearanceSegment.selectedSegment = 1
        case .light: appearanceSegment.selectedSegment = 2
        }
    }

    @objc private func appearanceChanged() {
        let mode: AppearanceMode
        switch appearanceSegment.selectedSegment {
        case 1: mode = .dark
        case 2: mode = .light
        default: mode = .system
        }
        applyAppearance(mode)
        if RotationManager.shared.config == nil {
            RotationManager.shared.config = AppConfig()
        }
        RotationManager.shared.config?.appearanceMode = mode
        RotationManager.shared.config?.save()
    }

    private func applyAppearance(_ mode: AppearanceMode) {
        switch mode {
        case .system: window.appearance = nil
        case .dark: window.appearance = NSAppearance(named: .darkAqua)
        case .light: window.appearance = NSAppearance(named: .aqua)
        }
    }

    private func setupActionRow() {
        applyButton.target = self
        applyButton.action = #selector(applyTapped)
        applyButton.bezelStyle = .rounded
        applyButton.keyEquivalent = "\r"

        nextButton.target = self
        nextButton.action = #selector(nextTapped)
        nextButton.bezelStyle = .rounded

        backButton.target = self
        backButton.action = #selector(backTapped)
        backButton.bezelStyle = .rounded

        retireButton.target = self
        retireButton.action = #selector(retireTapped)
        retireButton.bezelStyle = .rounded
        retireButton.contentTintColor = .systemOrange

        stopButton.target = self
        stopButton.action = #selector(stopTapped)
        stopButton.bezelStyle = .rounded
        stopButton.contentTintColor = .systemRed
    }

    private func setupStatusRow() {
        statusLabel.textColor = .systemGreen
        statusLabel.font = NSFont.systemFont(ofSize: 12)
        statusLabel.maximumNumberOfLines = 2
        statusLabel.lineBreakMode = .byWordWrapping

        applySpinner.style = .spinning
        applySpinner.controlSize = .small
        applySpinner.isDisplayedWhenStopped = false
    }

    private func layoutConstraints() {
        let c = window.contentView!
        let m: CGFloat = 20

        statusLeadingPlain = statusLabel.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: m)
        statusLeadingSpinner = statusLabel.leadingAnchor.constraint(equalTo: applySpinner.trailingAnchor, constant: 6)

        NSLayoutConstraint.activate([
            dropZone.topAnchor.constraint(equalTo: c.topAnchor, constant: m),
            dropZone.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: m),
            dropZone.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -m),
            dropZone.heightAnchor.constraint(equalToConstant: 80),

            browseButton.topAnchor.constraint(equalTo: dropZone.bottomAnchor, constant: 14),
            browseButton.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -m),
            browseButton.widthAnchor.constraint(equalToConstant: 90),

            pathLabel.centerYAnchor.constraint(equalTo: browseButton.centerYAnchor),
            pathLabel.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: m),
            pathLabel.trailingAnchor.constraint(equalTo: browseButton.leadingAnchor, constant: -10),

            separator.topAnchor.constraint(equalTo: browseButton.bottomAnchor, constant: 14),
            separator.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: m),
            separator.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -m),

            // Interval row
            intervalLabel.topAnchor.constraint(equalTo: separator.bottomAnchor, constant: 14),
            intervalLabel.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: m),
            intervalLabel.widthAnchor.constraint(equalToConstant: 52),

            intervalPopup.centerYAnchor.constraint(equalTo: intervalLabel.centerYAnchor),
            intervalPopup.leadingAnchor.constraint(equalTo: intervalLabel.trailingAnchor, constant: 6),
            intervalPopup.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -m),

            // Play mode row
            playModeLabel.topAnchor.constraint(equalTo: intervalPopup.bottomAnchor, constant: 10),
            playModeLabel.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: m),
            playModeLabel.widthAnchor.constraint(equalToConstant: 52),

            playModePopup.centerYAnchor.constraint(equalTo: playModeLabel.centerYAnchor),
            playModePopup.leadingAnchor.constraint(equalTo: playModeLabel.trailingAnchor, constant: 6),
            playModePopup.widthAnchor.constraint(equalToConstant: 130),

            // Display mode (same row as play mode)
            displayModeLabel.centerYAnchor.constraint(equalTo: playModeLabel.centerYAnchor),
            displayModeLabel.leadingAnchor.constraint(equalTo: playModePopup.trailingAnchor, constant: 12),

            displayModePopup.centerYAnchor.constraint(equalTo: displayModeLabel.centerYAnchor),
            displayModePopup.leadingAnchor.constraint(equalTo: displayModeLabel.trailingAnchor, constant: 6),
            displayModePopup.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -m),

            // Appearance row
            appearanceLabel.topAnchor.constraint(equalTo: playModePopup.bottomAnchor, constant: 12),
            appearanceLabel.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: m),
            appearanceLabel.widthAnchor.constraint(equalToConstant: 52),

            appearanceSegment.centerYAnchor.constraint(equalTo: appearanceLabel.centerYAnchor),
            appearanceSegment.leadingAnchor.constraint(equalTo: appearanceLabel.trailingAnchor, constant: 6),
        ])

        // Collapsible sections, each below the previous one.
        var last = filters.install(in: window, below: appearanceSegment.bottomAnchor, spacing: 12, margin: m)
        last = cache.install(in: window, below: last.bottomAnchor, spacing: 8, margin: m)
        last = displays.install(in: window, below: last.bottomAnchor, spacing: 8, margin: m)
        #if DEBUG_UI
        last = debug.install(in: window, below: last.bottomAnchor, spacing: 8, margin: m)
        #endif

        NSLayoutConstraint.activate([
            // Action row
            stopButton.topAnchor.constraint(equalTo: last.bottomAnchor, constant: 10),
            stopButton.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: m),

            retireButton.centerYAnchor.constraint(equalTo: stopButton.centerYAnchor),
            retireButton.leadingAnchor.constraint(equalTo: stopButton.trailingAnchor, constant: 8),

            backButton.centerYAnchor.constraint(equalTo: stopButton.centerYAnchor),
            backButton.trailingAnchor.constraint(equalTo: nextButton.leadingAnchor, constant: -8),

            nextButton.centerYAnchor.constraint(equalTo: stopButton.centerYAnchor),
            nextButton.trailingAnchor.constraint(equalTo: applyButton.leadingAnchor, constant: -8),

            applyButton.centerYAnchor.constraint(equalTo: stopButton.centerYAnchor),
            applyButton.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -m),
            applyButton.widthAnchor.constraint(equalToConstant: 80),

            // Status row
            statusLabel.topAnchor.constraint(equalTo: stopButton.bottomAnchor, constant: 8),
            statusLeadingPlain,
            applySpinner.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: m),
            applySpinner.centerYAnchor.constraint(equalTo: statusLabel.firstBaselineAnchor, constant: -4),
            statusLabel.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -m),
            statusLabel.bottomAnchor.constraint(lessThanOrEqualTo: c.bottomAnchor, constant: -m),
        ])
    }

    func syncUI() {
        let rm = RotationManager.shared
        let rotating = rm.isActive

        if rotating, let cfg = rm.config, let folderPath = cfg.folderPath {
            selectedPath = folderPath
            selectedIsFolder = true
            intervalPopup.selectItem(at: IntervalPreset.indexForSeconds(cfg.intervalSeconds))
            playModePopup.selectItem(at: cfg.playMode == .shuffle ? 0 : 1)
        }

        if let cfg = rm.config {
            selectDisplayMode(cfg.displayMode)
            selectAppearance(cfg.appearanceMode)
            applyAppearance(cfg.appearanceMode)
        }

        if let path = selectedPath {
            let name = (path as NSString).lastPathComponent
            pathLabel.stringValue = selectedIsFolder ? "\(name)/" : name
            pathLabel.toolTip = path
        } else {
            pathLabel.stringValue = "No selection"
            pathLabel.toolTip = nil
        }

        intervalLabel.isHidden = !selectedIsFolder
        intervalPopup.isHidden = !selectedIsFolder
        playModeLabel.isHidden = !selectedIsFolder
        playModePopup.isHidden = !selectedIsFolder
        let sequential = (RotationManager.shared.config?.playMode ?? .shuffle) == .sequential
        nextButton.isHidden = !rotating
        backButton.isHidden = !rotating || !sequential
        retireButton.isHidden = !rotating
        stopButton.isHidden = !rotating

        filters.updateTitle()
        cache.updateTitle()

        applyButton.isEnabled = selectedPath != nil

        if rotating, let cfg = rm.config, let folderPath = cfg.folderPath {
            if let errMsg = WallpaperSetter.readError() {
                statusLabel.stringValue = "Last rotation error: \(errMsg)"
                statusLabel.textColor = .systemRed
            } else {
                let options = ScanOptions(from: cfg)
                let images = imageFiles(in: URL(fileURLWithPath: folderPath), options: options)
                let presetTitle = IntervalPreset.all[
                    IntervalPreset.indexForSeconds(cfg.intervalSeconds)
                ].title.lowercased()
                let modeName = cfg.playMode == .shuffle ? "shuffle" : "sequential"
                statusLabel.stringValue = "Rotating \(images.count) images, \(presetTitle), \(modeName)"
                statusLabel.textColor = .systemGreen
            }
        } else {
            statusLabel.stringValue = ""
        }

        syncApplyIndicator()
    }

    private func syncApplyIndicator() {
        let applying = WallpaperSetter.isApplying
        // Deactivate before activating so the two leading constraints never conflict.
        let (on, off) = applying ? (statusLeadingSpinner!, statusLeadingPlain!) : (statusLeadingPlain!, statusLeadingSpinner!)
        off.isActive = false
        on.isActive = true
        if applying {
            applySpinner.startAnimation(nil)
            statusLabel.stringValue = "Applying wallpaper\u{2026} macOS can take up to a minute."
            statusLabel.textColor = .secondaryLabelColor
        } else {
            applySpinner.stopAnimation(nil)
        }
    }

    func handleFile(_ url: URL) {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)

        if isDir.boolValue {
            let options = ScanOptions(from: RotationManager.shared.config ?? AppConfig())
            let images = scanImages(in: url, options: options)
            guard !images.isEmpty else {
                showError("No image files found in \(url.lastPathComponent).")
                return
            }
            selectedPath = url.path
            selectedIsFolder = true
            startRotation(folderPath: url.path)
            syncUI()
        } else if imageExtensions.contains(url.pathExtension.lowercased()) {
            RotationManager.shared.stop()
            selectedPath = url.path
            selectedIsFolder = false
            syncUI()
            applySelection()
        }
    }

    private func startRotation(folderPath: String) {
        let seconds = IntervalPreset.all[intervalPopup.indexOfSelectedItem].seconds
        RotationManager.shared.start(folderPath: folderPath, intervalSeconds: seconds,
                                     displayMode: selectedDisplayMode(), playMode: selectedPlayMode())
    }

    private func applySelection() {
        guard let path = selectedPath else { return }
        filters.save()

        if selectedIsFolder {
            let options = ScanOptions(from: RotationManager.shared.config ?? AppConfig())
            let images = scanImages(in: URL(fileURLWithPath: path), options: options)
            guard !images.isEmpty else {
                showError("No image files in folder.")
                return
            }
            startRotation(folderPath: path)
            DebugLog.record(action: "apply-folder", image: path)
            syncUI()
        } else {
            RotationManager.shared.stop()
            let displayMode = selectedDisplayMode()
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                do {
                    try RotationManager.shared.applySingleImage(at: path, displayMode: displayMode)
                    DebugLog.record(action: "apply-image", image: path)
                    DispatchQueue.main.async { self?.syncUI() }
                } catch {
                    DispatchQueue.main.async { showError(error.localizedDescription) }
                }
            }
            syncUI()
        }
    }

    private func selectedDisplayMode() -> DisplayMode {
        switch displayModePopup.indexOfSelectedItem {
        case 1: return .fit
        case 2: return .fill
        default: return .span
        }
    }

    private func selectedPlayMode() -> PlayMode {
        return playModePopup.indexOfSelectedItem == 0 ? .shuffle : .sequential
    }

    @objc private func playModeChanged() {
        if var cfg = RotationManager.shared.config {
            cfg.playMode = selectedPlayMode()
            RotationManager.shared.config = cfg
            cfg.save()
        }
        RotationManager.shared.resetShuffle()
        syncUI()
    }

    @objc private func displayModeChanged() {
        let mode = selectedDisplayMode()
        if var cfg = RotationManager.shared.config {
            cfg.displayMode = mode
            RotationManager.shared.config = cfg
            cfg.save()
        }
        if RotationManager.shared.lastAppliedImagePath != nil {
            DispatchQueue.global(qos: .userInitiated).async {
                RotationManager.shared.reapplyCurrent()
            }
        }
    }

    @objc private func browseTapped() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image, .folder]
        panel.message = "Choose an image or a folder of images"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        handleFile(url)
    }

    @objc private func applyTapped() {
        applySelection()
    }

    @objc private func nextTapped() {
        RotationManager.shared.applyNext()
        syncUI()
    }

    @objc private func backTapped() {
        RotationManager.shared.applyPrevious()
        syncUI()
    }

    @objc private func retireTapped() {
        RotationManager.shared.retireCurrent()
        syncUI()
    }

    @objc private func stopTapped() {
        RotationManager.shared.stop()
        selectedPath = nil
        selectedIsFolder = false
        syncUI()
    }
}
