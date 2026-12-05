#if DEBUG_UI
import AppKit
import SpanWallpaperLib

/// Debug log toggle and viewer. Test builds only (`-DDEBUG_UI`).
final class DebugSection: CollapsibleSection {
    private let debugCheckbox = NSButton(checkboxWithTitle: "Enable debug log", target: nil, action: nil)
    private let debugViewButton = NSButton(title: "View Log", target: nil, action: nil)

    init() {
        super.init(title: "Debug", expandedHeight: 60)
    }

    override func titleSuffix() -> String {
        (RotationManager.shared.config ?? AppConfig()).debugLog ? " (on)" : ""
    }

    override func buildContent() {
        addToContainer([debugCheckbox, debugViewButton])

        debugCheckbox.target = self
        debugCheckbox.action = #selector(debugCheckboxChanged)
        debugCheckbox.contentTintColor = .secondaryLabelColor
        debugCheckbox.state = (RotationManager.shared.config ?? AppConfig()).debugLog ? .on : .off

        CollapsibleSection.smallButton(debugViewButton)
        debugViewButton.contentTintColor = .secondaryLabelColor
        debugViewButton.target = self
        debugViewButton.action = #selector(viewDebugLog)

        NSLayoutConstraint.activate([
            debugCheckbox.topAnchor.constraint(equalTo: container.topAnchor, constant: 4),
            debugCheckbox.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            debugViewButton.topAnchor.constraint(equalTo: debugCheckbox.bottomAnchor, constant: 8),
            debugViewButton.leadingAnchor.constraint(equalTo: container.leadingAnchor),
        ])
    }

    @objc private func debugCheckboxChanged() {
        var config = RotationManager.shared.config ?? AppConfig()
        config.debugLog = debugCheckbox.state == .on
        RotationManager.shared.config = config
        config.save()
        updateTitle()
    }

    @objc private func viewDebugLog() {
        let logURL = AppPaths.supportDir.appendingPathComponent("debug.log")
        if FileManager.default.fileExists(atPath: logURL.path) {
            NSWorkspace.shared.open(logURL)
        } else {
            let alert = NSAlert()
            alert.messageText = "No Debug Log"
            alert.informativeText = "Enable the debug log and perform some actions first."
            alert.runModal()
        }
    }
}
#endif
