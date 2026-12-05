import CoreGraphics

public enum ImageMath {
    public static func sourceFillRect(sourceSize src: CGSize, canvas: CGSize) -> CGRect {
        let srcAspect = src.width / src.height
        let canvasAspect = canvas.width / canvas.height

        if srcAspect > canvasAspect {
            let cropW = src.height * canvasAspect
            return CGRect(x: (src.width - cropW) / 2.0, y: 0,
                          width: cropW, height: src.height)
        } else {
            let cropH = src.width / canvasAspect
            return CGRect(x: 0, y: (src.height - cropH) / 2.0,
                          width: src.width, height: cropH)
        }
    }

    /// Default tolerance for `bestAspectMatch`, as a log ratio (0.2 ≈ 22%): accepts 16:10 vs 16:9
    /// but never a single-screen image for two side-by-side screens (a 2x difference).
    public static let defaultMaxAspectDistance: CGFloat = 0.2

    /// Index of the size whose aspect ratio is closest to `canvas`, or nil when none is within
    /// `maxLogDistance` (or the list is empty). Degenerate sizes never match.
    public static func bestAspectMatch(_ sizes: [CGSize], canvas: CGSize,
                                       maxLogDistance: CGFloat = defaultMaxAspectDistance) -> Int? {
        guard canvas.width > 0, canvas.height > 0 else { return nil }
        let target = log(canvas.width / canvas.height)
        var best: (index: Int, distance: CGFloat)?
        for (i, size) in sizes.enumerated() where size.width > 0 && size.height > 0 {
            let distance = abs(log(size.width / size.height) - target)
            if distance <= maxLogDistance && distance < (best?.distance ?? .greatestFiniteMagnitude) {
                best = (i, distance)
            }
        }
        return best?.index
    }
}
