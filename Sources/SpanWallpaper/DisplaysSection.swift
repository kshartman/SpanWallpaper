import AppKit
import SpanWallpaperLib

/// Per-layout rotation folders (1, 2, 3, 3 wide) and offline images, one "label  Choose...  name  ✕"
/// row each. Layout keys come from `DisplayLayout`.
final class DisplaysSection: CollapsibleSection {
    private struct Row {
        let key: String
        let label: NSTextField
        let button = NSButton(title: "Choose...", target: nil, action: nil)
        let path = NSTextField(labelWithString: "Not set")
        let clear = NSButton(title: "\u{2715}", target: nil, action: nil)

        init(key: String, label: String) {
            self.key = key
            self.label = NSTextField(labelWithString: label)
        }

        var views: [NSView] { [label, button, path, clear] }
    }

    private static let keys = ["1", "2", "3", DisplayLayout.tripleWideKey]
    private let folderRows = zip(keys, ["1:", "2:", "3:", "3 wide:"]).map { Row(key: $0, label: $1) }
    private let offlineRows = zip(keys, ["1", "2", "3", "3 wide"]).map { Row(key: $0, label: "Offline \($1):") }

    init() {
        super.init(title: "Displays")
    }

    override func bottomView() -> NSView { offlineRows.last?.button ?? container }

    override func titleSuffix() -> String {
        let count = (RotationManager.shared.config ?? AppConfig()).monitorFolders?.values.filter { !$0.isEmpty }.count ?? 0
        return count > 0 ? " (\(count) set)" : ""
    }

    override func buildContent() {
        addToContainer((folderRows + offlineRows).flatMap(\.views))

        for (i, row) in folderRows.enumerated() {
            style(row, tag: i, browse: #selector(folderBrowse(_:)), clear: #selector(folderClearTapped(_:)))
        }
        for (i, row) in offlineRows.enumerated() {
            style(row, tag: i, browse: #selector(offlineBrowse(_:)), clear: #selector(offlineClearTapped(_:)))
            row.button.toolTip = "Image copied into SpanWallpaper and shown for this layout when the image folder is unavailable"
        }
        folderRows[3].button.toolTip = "Folder for three screens in a row (wider than 3:1). Uses the 3-display folder when not set."

        layoutRows()
        sync()
    }

    private func style(_ row: Row, tag: Int, browse: Selector, clear: Selector) {
        CollapsibleSection.caption(row.label, color: .secondaryLabelColor)

        row.path.textColor = .tertiaryLabelColor
        row.path.font = NSFont.systemFont(ofSize: 11)
        row.path.lineBreakMode = .byTruncatingMiddle
        row.path.maximumNumberOfLines = 1
        row.path.setContentHuggingPriority(.defaultLow, for: .horizontal)
        row.path.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        CollapsibleSection.smallButton(row.button)
        row.button.setContentHuggingPriority(.required, for: .horizontal)
        row.button.setContentCompressionResistancePriority(.required, for: .horizontal)
        row.button.target = self
        row.button.action = browse
        row.button.tag = tag

        row.clear.isBordered = false
        row.clear.font = NSFont.systemFont(ofSize: 12)
        row.clear.contentTintColor = .tertiaryLabelColor
        row.clear.target = self
        row.clear.action = clear
        row.clear.tag = tag
    }

    /// Rows stacked top to bottom; the "1:"/"2:"/"3:" labels share a fixed width so their buttons line up.
    private func layoutRows() {
        var rowAbove: NSView?
        for row in folderRows + offlineRows {
            NSLayoutConstraint.activate([
                row.label.topAnchor.constraint(equalTo: rowAbove?.bottomAnchor ?? container.topAnchor,
                                               constant: rowAbove == nil ? 4 : 8),
                row.label.leadingAnchor.constraint(equalTo: container.leadingAnchor),

                row.button.centerYAnchor.constraint(equalTo: row.label.centerYAnchor),
                row.button.leadingAnchor.constraint(equalTo: row.label.trailingAnchor, constant: 4),

                row.path.centerYAnchor.constraint(equalTo: row.label.centerYAnchor),
                row.path.leadingAnchor.constraint(equalTo: row.button.trailingAnchor, constant: 6),
                row.path.trailingAnchor.constraint(equalTo: row.clear.leadingAnchor, constant: -4),

                row.clear.centerYAnchor.constraint(equalTo: row.label.centerYAnchor),
                row.clear.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                row.clear.widthAnchor.constraint(equalToConstant: 20),
            ])
            rowAbove = row.label
        }
        for row in folderRows.prefix(3) {
            row.label.widthAnchor.constraint(equalToConstant: 18).isActive = true
        }
    }

    /// Refreshes every row from the config and the offline image folder.
    func sync() {
        let folders = (RotationManager.shared.config ?? AppConfig()).monitorFolders ?? [:]
        for row in folderRows {
            let folder = folders[row.key].flatMap { $0.isEmpty ? nil : $0 }
            show(folder.map { ($0 as NSString).lastPathComponent }, tooltip: folder, in: row)
        }
        for row in offlineRows {
            let picked = DesktopOverlay.fallbackURL(forKey: row.key)
            show(picked.map(DesktopOverlay.originalName(of:)), tooltip: picked?.path, in: row)
        }
        updateTitle()
    }

    private func show(_ name: String?, tooltip: String?, in row: Row) {
        row.path.stringValue = name ?? "Not set"
        row.path.toolTip = tooltip
        row.clear.isHidden = name == nil
    }

    private func layoutName(_ key: String) -> String {
        key == DisplayLayout.tripleWideKey ? "three displays in a row" : "\(key) display(s)"
    }

    // MARK: - Folders

    @objc private func folderBrowse(_ sender: NSButton) {
        let key = folderRows[sender.tag].key
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Choose folder for \(layoutName(key))"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        setFolder(url.path, forKey: key)
    }

    @objc private func folderClearTapped(_ sender: NSButton) {
        setFolder(nil, forKey: folderRows[sender.tag].key)
    }

    private func setFolder(_ path: String?, forKey key: String) {
        var config = RotationManager.shared.config ?? AppConfig()
        var folders = config.monitorFolders ?? [:]
        folders[key] = path
        config.monitorFolders = folders.isEmpty ? nil : folders
        RotationManager.shared.config = config
        config.save()
        sync()
    }

    // MARK: - Offline images

    /// Picking replaces the image previously picked for that layout.
    @objc private func offlineBrowse(_ sender: NSButton) {
        let key = offlineRows[sender.tag].key
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        panel.message = "Choose the image to show for \(layoutName(key)) when the image folder is unavailable"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        setOfflineImage(url, forKey: key)
    }

    @objc private func offlineClearTapped(_ sender: NSButton) {
        setOfflineImage(nil, forKey: offlineRows[sender.tag].key)
    }

    private func setOfflineImage(_ url: URL?, forKey key: String) {
        do {
            try DesktopOverlay.setFallback(url, forKey: key)
        } catch {
            showError("Could not copy the offline image: \(error.localizedDescription)")
        }
        sync()
    }
}
