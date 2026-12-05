import AppKit

/// A "▶ Title" toggle with a container below it that expands to fit its contents, growing the
/// window downward. Subclasses add their controls to `container` in `buildContent()`, return
/// the lowest control from `bottomView()`, and can show state in the title via `titleSuffix()`.
class CollapsibleSection: NSObject {
    let toggle = NSButton(title: "", target: nil, action: nil)
    let container = NSView()

    private let title: String
    /// Collapsed: container height 0. Expanded: container bottom just below `bottomView()`.
    private var collapsedConstraint: NSLayoutConstraint!
    private var fitConstraint: NSLayoutConstraint!
    private(set) var isExpanded = false
    private weak var window: NSWindow?

    init(title: String) {
        self.title = title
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
        collapsedConstraint = container.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            collapsedConstraint,
            toggle.topAnchor.constraint(equalTo: anchor, constant: spacing),
            toggle.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: m),
            container.topAnchor.constraint(equalTo: toggle.bottomAnchor, constant: 8),
            container.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: m + 12),
            container.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -m),
        ])

        buildContent()
        fitConstraint = container.bottomAnchor.constraint(equalTo: bottomView().bottomAnchor, constant: 4)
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

    /// Override to return the lowest control; the expanded container ends just below it.
    func bottomView() -> NSView { container }

    /// Override to show state next to the title, e.g. " (2 active)".
    func titleSuffix() -> String { "" }

    func updateTitle() {
        let arrow = isExpanded ? "\u{25BC}" : "\u{25B6}"
        toggle.title = "\(arrow)  \(title)\(titleSuffix())"
    }

    @objc private func toggleTapped() {
        isExpanded.toggle()
        let delta: CGFloat
        if isExpanded {
            // Measure the contents with the fit constraint before laying out the window.
            collapsedConstraint.isActive = false
            fitConstraint.isActive = true
            delta = container.fittingSize.height
        } else {
            delta = -container.frame.height
            fitConstraint.isActive = false
            collapsedConstraint.isActive = true
        }
        container.isHidden = !isExpanded

        if let window {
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
