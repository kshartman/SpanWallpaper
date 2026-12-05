import XCTest
@testable import SpanWallpaperLib

final class DisplayLayoutTests: XCTestCase {

    // Two 1920x1080 monitors plus a 1512x982 laptop in a row.
    private let tripleRow = CGSize(width: 5352, height: 1080)
    // A 1920x1080 TV centered above two 1920x1080 monitors.
    private let tripleTall = CGSize(width: 3840, height: 2160)

    func testTripleInARowIsWide() {
        XCTAssertEqual(DisplayLayout.keys(displayCount: 3, canvas: tripleRow), ["3w", "3"])
    }

    func testTripleWithScreenAboveIsNotWide() {
        XCTAssertEqual(DisplayLayout.keys(displayCount: 3, canvas: tripleTall), ["3"])
    }

    func testOtherCountsUseCountOnly() {
        XCTAssertEqual(DisplayLayout.keys(displayCount: 2, canvas: CGSize(width: 3840, height: 1080)), ["2"])
        XCTAssertEqual(DisplayLayout.keys(displayCount: 1, canvas: CGSize(width: 1920, height: 1080)), ["1"])
        XCTAssertEqual(DisplayLayout.keys(displayCount: 3, canvas: .zero), ["3"])
    }

    func testWideFolderPreferredWhenSet() {
        let folders = ["3": "/tall", "3w": "/wide"]
        XCTAssertEqual(DisplayLayout.value(in: folders, displayCount: 3, canvas: tripleRow), "/wide")
        XCTAssertEqual(DisplayLayout.value(in: folders, displayCount: 3, canvas: tripleTall), "/tall")
    }

    func testWideFallsBackToTripleFolder() {
        XCTAssertEqual(DisplayLayout.value(in: ["3": "/tall"], displayCount: 3, canvas: tripleRow), "/tall")
        XCTAssertEqual(DisplayLayout.value(in: ["3": "/tall", "3w": ""], displayCount: 3, canvas: tripleRow), "/tall")
    }

    func testMissingValues() {
        XCTAssertNil(DisplayLayout.value(in: nil, displayCount: 2, canvas: tripleRow))
        XCTAssertNil(DisplayLayout.value(in: ["1": "/one"], displayCount: 2, canvas: CGSize(width: 3840, height: 1080)))
    }
}
