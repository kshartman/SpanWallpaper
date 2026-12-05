import CoreGraphics

/// Keys for per-layout settings (rotation folders in `AppConfig.monitorFolders`, offline images).
/// Usually the display count ("1", "2", "3"); three screens in a row get their own key, "3w",
/// because they need wide panoramas while three screens with one above the others need ~16:9.
public enum DisplayLayout {
    public static let tripleWideKey = "3w"

    /// Three screens whose combined bounding box is wider than this count as "wide" (in a row,
    /// ~5:1). A screen above two others gives ~16:9, well below it.
    public static let wideAspectThreshold: CGFloat = 3.0

    /// Lookup keys for a layout, most specific first: three wide screens try "3w", then "3".
    public static func keys(displayCount: Int, canvas: CGSize) -> [String] {
        let countKey = String(displayCount)
        guard displayCount == 3, canvas.height > 0,
              canvas.width / canvas.height > wideAspectThreshold else { return [countKey] }
        return [tripleWideKey, countKey]
    }

    /// The first non-empty value for the layout's keys, e.g. the rotation folder to use.
    public static func value(in map: [String: String]?, displayCount: Int, canvas: CGSize) -> String? {
        guard let map else { return nil }
        for key in keys(displayCount: displayCount, canvas: canvas) {
            if let value = map[key], !value.isEmpty { return value }
        }
        return nil
    }
}
