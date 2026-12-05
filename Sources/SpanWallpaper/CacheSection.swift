import AppKit
import SpanWallpaperLib

/// macOS wallpaper cache: auto-clear on rotation (legacy mode) and a manual clear. Needs Full Disk Access.
final class CacheSection: CollapsibleSection {
    private let autoClearCheckbox = NSButton(checkboxWithTitle: "Auto-clear wallpaper cache on rotation", target: nil, action: nil)
    private let cacheButton = NSButton(title: "Clear Cache Now", target: nil, action: nil)

    init() {
        super.init(title: "Cache", expandedHeight: 60)
    }

    override func titleSuffix() -> String {
        (RotationManager.shared.config ?? AppConfig()).autoClearCache ? " (auto)" : ""
    }

    override func buildContent() {
        addToContainer([autoClearCheckbox, cacheButton])

        autoClearCheckbox.target = self
        autoClearCheckbox.action = #selector(autoClearChanged)
        autoClearCheckbox.contentTintColor = .secondaryLabelColor
        autoClearCheckbox.state = (RotationManager.shared.config ?? AppConfig()).autoClearCache ? .on : .off

        CollapsibleSection.smallButton(cacheButton)
        cacheButton.contentTintColor = .secondaryLabelColor
        cacheButton.target = self
        cacheButton.action = #selector(clearCacheTapped)

        NSLayoutConstraint.activate([
            autoClearCheckbox.topAnchor.constraint(equalTo: container.topAnchor, constant: 4),
            autoClearCheckbox.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            cacheButton.topAnchor.constraint(equalTo: autoClearCheckbox.bottomAnchor, constant: 8),
            cacheButton.leadingAnchor.constraint(equalTo: container.leadingAnchor),
        ])
    }

    @objc private func autoClearChanged() {
        let wantOn = autoClearCheckbox.state == .on
        if wantOn && !WallpaperCache.hasFDA() {
            autoClearCheckbox.state = .off
            promptForFDA()
            return
        }
        var config = RotationManager.shared.config ?? AppConfig()
        config.autoClearCache = wantOn
        config.cacheAccessConfirmed = wantOn
        RotationManager.shared.config = config
        config.save()
        updateTitle()
    }

    @objc private func clearCacheTapped() {
        if !WallpaperCache.hasFDA() {
            promptForFDA()
            return
        }

        let size = WallpaperCache.formattedSize()
        let alert = NSAlert()
        alert.alertStyle = .informational

        if size == "empty" {
            alert.messageText = "macOS Wallpaper Cache"
            alert.informativeText = "The cache is empty. Nothing to clear."
            alert.addButton(withTitle: "OK")
            alert.runModal()
            return
        }

        alert.messageText = "Clear macOS Wallpaper Cache"
        alert.informativeText = "macOS has cached \(size) of wallpaper data. This is safe to delete — macOS will regenerate files as needed."
        alert.addButton(withTitle: "Clear \(size)")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        var config = RotationManager.shared.config ?? AppConfig()
        config.cacheAccessConfirmed = true
        RotationManager.shared.config = config
        config.save()

        let deleted = WallpaperCache.purge(keeping: 0)
        if deleted > 0 {
            Log.info("Cleared \(deleted) macOS wallpaper cache files (\(size))")
        }
    }

    private func promptForFDA() {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Full Disk Access Required"
        alert.informativeText = "SpanWallpaper needs Full Disk Access to manage the macOS wallpaper cache.\n\n1. Click the \"+\" button below the app list\n2. Navigate to Applications and select SpanWallpaper\n3. Come back here and try again\n\nThis is a one-time setup."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }
}
