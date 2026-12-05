import Foundation

public let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tiff", "tif", "bmp", "webp"]

/// Leftover `.<uuid>.tmp` files from an interrupted JPEG write. Slice files themselves are never
/// cleaned: WallpaperAgent may still reference them.
public enum TempFileMatch {
    private static let tempPattern = try! NSRegularExpression(pattern: "^\\.[0-9A-Fa-f-]+\\.tmp$")

    public static func isTempFile(_ name: String) -> Bool {
        tempPattern.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
    }
}
