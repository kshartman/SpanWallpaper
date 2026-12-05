import AppKit
import SpanWallpaperLib

/// Folder scan filters: subfolders, exclude patterns ("retired" is always excluded), size limits.
final class FiltersSection: CollapsibleSection, NSTextFieldDelegate {
    /// Called after the filters are saved, so the window can refresh (e.g. the image count).
    var onChange: (() -> Void)?

    private let recursiveCheckbox = NSButton(checkboxWithTitle: "Scan subfolders", target: nil, action: nil)
    private let excludeLabel = NSTextField(labelWithString: "Exclude:")
    private let excludeFixedTag = NSTextField(labelWithString: "retired")
    private let excludePlusLabel = NSTextField(labelWithString: "+")
    private let excludeField = NSTextField()
    private let minSizeLabel = NSTextField(labelWithString: "Min size:")
    private let minWidthField = NSTextField()
    private let minWidthSuffix = NSTextField(labelWithString: "W")
    private let minSizeX = NSTextField(labelWithString: "\u{00D7}")
    private let minHeightField = NSTextField()
    private let minHeightSuffix = NSTextField(labelWithString: "H")
    private let maxSizeLabel = NSTextField(labelWithString: "Max size:")
    private let maxWidthField = NSTextField()
    private let maxWidthSuffix = NSTextField(labelWithString: "W")
    private let maxSizeX = NSTextField(labelWithString: "\u{00D7}")
    private let maxHeightField = NSTextField()
    private let maxHeightSuffix = NSTextField(labelWithString: "H")

    init() {
        super.init(title: "Filters", expandedHeight: 140)
    }

    override func titleSuffix() -> String {
        let count = activeFilterCount()
        return count > 0 ? " (\(count) active)" : ""
    }

    override func buildContent() {
        addToContainer([recursiveCheckbox, excludeLabel, excludeFixedTag, excludePlusLabel, excludeField,
                        minSizeLabel, minWidthField, minWidthSuffix, minSizeX, minHeightField, minHeightSuffix,
                        maxSizeLabel, maxWidthField, maxWidthSuffix, maxSizeX, maxHeightField, maxHeightSuffix])
        style()
        loadFromConfig()
        layout()
    }

    private func style() {
        recursiveCheckbox.target = self
        recursiveCheckbox.action = #selector(filterChanged)
        recursiveCheckbox.contentTintColor = .secondaryLabelColor

        for label in [excludeLabel, excludePlusLabel, minSizeLabel, maxSizeLabel,
                      minWidthSuffix, minHeightSuffix, maxWidthSuffix, maxHeightSuffix, minSizeX, maxSizeX] {
            CollapsibleSection.caption(label)
        }

        excludeFixedTag.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        excludeFixedTag.textColor = .tertiaryLabelColor
        excludeFixedTag.drawsBackground = true
        excludeFixedTag.backgroundColor = .quaternaryLabelColor
        excludeFixedTag.isBordered = false
        excludeFixedTag.isEditable = false
        excludeFixedTag.isSelectable = false
        excludeFixedTag.alignment = .center
        excludeFixedTag.wantsLayer = true
        excludeFixedTag.layer?.cornerRadius = 3

        excludePlusLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)

        for field in [excludeField, minWidthField, minHeightField, maxWidthField, maxHeightField] {
            field.font = NSFont.systemFont(ofSize: 12)
            field.isBordered = true
            field.drawsBackground = true
            field.backgroundColor = .controlBackgroundColor
            field.textColor = .labelColor
            field.focusRingType = .none
            field.delegate = self
        }

        excludeField.placeholderString = "temp, old-*"
        minWidthField.placeholderString = "width"
        minHeightField.placeholderString = "height"
        maxWidthField.placeholderString = "width"
        maxHeightField.placeholderString = "height"
    }

    private func loadFromConfig() {
        let config = RotationManager.shared.config ?? AppConfig()
        recursiveCheckbox.state = config.recursive ? .on : .off
        excludeField.stringValue = config.excludePatterns.filter { $0 != "retired" }.joined(separator: ", ")
        minWidthField.stringValue = config.minWidth.map(String.init) ?? ""
        minHeightField.stringValue = config.minHeight.map(String.init) ?? ""
        maxWidthField.stringValue = config.maxWidth.map(String.init) ?? ""
        maxHeightField.stringValue = config.maxHeight.map(String.init) ?? ""
    }

    private func activeFilterCount() -> Int {
        let config = RotationManager.shared.config ?? AppConfig()
        let active = [!config.recursive, config.excludePatterns != ["retired"],
                      config.minWidth != nil, config.minHeight != nil,
                      config.maxWidth != nil, config.maxHeight != nil]
        return active.filter { $0 }.count
    }

    @objc private func filterChanged() {
        save()
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        save()
    }

    /// Writes the filter controls to the config and invalidates the folder scan cache.
    func save() {
        var config = RotationManager.shared.config ?? AppConfig()
        config.recursive = recursiveCheckbox.state == .on

        let additional = excludeField.stringValue.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0 != "retired" }
        config.excludePatterns = ["retired"] + additional

        config.minWidth = Int(minWidthField.stringValue)
        config.minHeight = Int(minHeightField.stringValue)
        config.maxWidth = Int(maxWidthField.stringValue)
        config.maxHeight = Int(maxHeightField.stringValue)

        RotationManager.shared.config = config
        config.save()

        FolderImageCache.shared.invalidate()
        updateTitle()
        onChange?()
    }

    /// One "label: width W × height H" row.
    private func sizeRow(label: NSTextField, below: NSLayoutYAxisAnchor,
                         fields: (NSTextField, NSTextField, NSTextField, NSTextField, NSTextField)) -> [NSLayoutConstraint] {
        let (widthField, widthSuffix, x, heightField, heightSuffix) = fields
        return [
            label.topAnchor.constraint(equalTo: below, constant: 12),
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            label.widthAnchor.constraint(equalToConstant: 55),

            widthField.centerYAnchor.constraint(equalTo: label.centerYAnchor),
            widthField.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 6),
            widthField.widthAnchor.constraint(equalToConstant: 65),
            widthField.heightAnchor.constraint(equalToConstant: 22),

            widthSuffix.centerYAnchor.constraint(equalTo: label.centerYAnchor),
            widthSuffix.leadingAnchor.constraint(equalTo: widthField.trailingAnchor, constant: 3),

            x.centerYAnchor.constraint(equalTo: label.centerYAnchor),
            x.leadingAnchor.constraint(equalTo: widthSuffix.trailingAnchor, constant: 6),

            heightField.centerYAnchor.constraint(equalTo: label.centerYAnchor),
            heightField.leadingAnchor.constraint(equalTo: x.trailingAnchor, constant: 6),
            heightField.widthAnchor.constraint(equalToConstant: 65),
            heightField.heightAnchor.constraint(equalToConstant: 22),

            heightSuffix.centerYAnchor.constraint(equalTo: label.centerYAnchor),
            heightSuffix.leadingAnchor.constraint(equalTo: heightField.trailingAnchor, constant: 3),
        ]
    }

    private func layout() {
        NSLayoutConstraint.activate([
            recursiveCheckbox.topAnchor.constraint(equalTo: container.topAnchor, constant: 4),
            recursiveCheckbox.leadingAnchor.constraint(equalTo: container.leadingAnchor),

            // Exclude: "retired" tag + additional patterns field
            excludeLabel.topAnchor.constraint(equalTo: recursiveCheckbox.bottomAnchor, constant: 12),
            excludeLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            excludeLabel.widthAnchor.constraint(equalToConstant: 55),

            excludeFixedTag.centerYAnchor.constraint(equalTo: excludeLabel.centerYAnchor),
            excludeFixedTag.leadingAnchor.constraint(equalTo: excludeLabel.trailingAnchor, constant: 6),
            excludeFixedTag.widthAnchor.constraint(equalToConstant: 52),
            excludeFixedTag.heightAnchor.constraint(equalToConstant: 20),

            excludePlusLabel.centerYAnchor.constraint(equalTo: excludeLabel.centerYAnchor),
            excludePlusLabel.leadingAnchor.constraint(equalTo: excludeFixedTag.trailingAnchor, constant: 6),

            excludeField.centerYAnchor.constraint(equalTo: excludeLabel.centerYAnchor),
            excludeField.leadingAnchor.constraint(equalTo: excludePlusLabel.trailingAnchor, constant: 6),
            excludeField.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            excludeField.heightAnchor.constraint(equalToConstant: 22),
        ]
        + sizeRow(label: minSizeLabel, below: excludeField.bottomAnchor,
                  fields: (minWidthField, minWidthSuffix, minSizeX, minHeightField, minHeightSuffix))
        + sizeRow(label: maxSizeLabel, below: minSizeLabel.bottomAnchor,
                  fields: (maxWidthField, maxWidthSuffix, maxSizeX, maxHeightField, maxHeightSuffix)))
    }
}
