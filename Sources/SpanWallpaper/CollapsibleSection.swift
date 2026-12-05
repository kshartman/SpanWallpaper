import AppKit

/// A "▶ Title" toggle with a container below it that expands to a fixed height, growing the
/// window downward. Subclasses add their controls to `container` in `buildContent()` and can
/// show state in the title via `titleSuffix()`.
class CollapsibleSection: NSObject {
    let toggle = NSButton(title: "", target: nil, action: nil)
    let container = NSView()

    private let title: String
    private let expandedHeight: CGFloat
    private var heightConstraint: NSLayoutConstraint!
    private(set) var isExpanded = false
    private weak var window: NSWindow?

    init(title: String, expandedHeight: CGFloat) {
        self.title = title
        self.expandedHeight = expandedHeight
        super.init()
    }

    /// Adds the toggle and container to `content` below `anchor`, builds the section's controls,
    /// and returns the container so the next row can be placed under it.
    @discardableResult
    func install(in window: NSWindow, below anchor: NSLayoutYAxisAnchor, spacing: CGFloat, margin m: CGFloat) -> NSView {
        self.window = window
        let content = window.contentView!
        for v: NSView in [toggle, container] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }

        toggle.isBordered = false
        toggle.setButtonType(.momentaryPushIn)
        toggle.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        toggle.contentTintColor = .secondaryLabelColor
        toggle.alignment = .left
        toggle.target = self
        toggle.action = #selector(toggleTapped)

        container.isHidden = true
        heightConstraint = container.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            heightConstraint,
            toggle.topAnchor.constraint(equalTo: anchor, constant: spacing),
            toggle.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: m),
            container.topAnchor.constraint(equalTo: toggle.bottomAnchor, constant: 8),
            container.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: m + 12),
            container.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -m),
        ])

        buildContent()
        updateTitle()
        return container
    }

    /// Adds `views` to the container, ready for Auto Layout.
    func addToContainer(_ views: [NSView]) {
        for v in views {
            v.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(v)
        }
    }

    /// Override to create, style and lay out the section's controls inside `container`.
    func buildContent() {}

    /// Override to show state next to the title, e.g. " (2 active)".
    func titleSuffix() -> String { "" }

    func updateTitle() {
        let arrow = isExpanded ? "\u{25BC}" : "\u{25B6}"
        toggle.title = "\(arrow)  \(title)\(titleSuffix())"
    }

    @objc private func toggleTapped() {
        isExpanded.toggle()
        container.isHidden = !isExpanded
        heightConstraint.constant = isExpanded ? expandedHeight : 0

        if let window {
            let delta = isExpanded ? expandedHeight : -expandedHeight
            var frame = window.frame
            frame.size.height += delta
            frame.origin.y -= delta
            window.setFrame(frame, display: true, animate: true)
        }
        updateTitle()
    }

    /// Small secondary label, as used for row captions in the sections.
    static func caption(_ field: NSTextField, color: NSColor = .tertiaryLabelColor) {
        field.textColor = color
        field.font = NSFont.systemFont(ofSize: 12)
    }

    /// Small rounded push button, as used for "Choose..." and section actions.
    static func smallButton(_ button: NSButton) {
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.font = NSFont.systemFont(ofSize: 11)
    }
}
