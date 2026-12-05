import XCTest
@testable import SpanWallpaperLib

final class FileCleanupTests: XCTestCase {

    func testMatchesOrphanedTmpFiles() {
        XCTAssertTrue(TempFileMatch.isTempFile(".550e8400-e29b-41d4-a716-446655440000.tmp"))
    }

    func testIgnoresOtherFiles() {
        XCTAssertFalse(TempFileMatch.isTempFile("550e8400.tmp"))
        XCTAssertFalse(TempFileMatch.isTempFile(".foo.jpg"))
        XCTAssertFalse(TempFileMatch.isTempFile("config.json"))
        XCTAssertFalse(TempFileMatch.isTempFile("A_2.jpg"))
        XCTAssertFalse(TempFileMatch.isTempFile("a1b2c3d4_12345.jpg"))
        XCTAssertFalse(TempFileMatch.isTempFile(".DS_Store"))
    }
}
