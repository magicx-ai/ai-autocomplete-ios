import UIKit
import XCTest
@testable import AIAutocompleteUIKit

final class OptionImageViewTests: XCTestCase {
    func testTallPictureNarrowsToItsOwnAspectRatio() {
        let ratio = OptionImageView.pictureWidthRatio(for: CGSize(width: 50, height: 100))
        XCTAssertEqual(ratio, 0.5, accuracy: 0.0001)
    }

    func testWidePictureSpansTheTile() {
        XCTAssertEqual(OptionImageView.pictureWidthRatio(for: CGSize(width: 300, height: 100)), 1)
    }

    func testSquarePictureFillsTheTile() {
        XCTAssertEqual(OptionImageView.pictureWidthRatio(for: CGSize(width: 80, height: 80)), 1)
    }

    func testUnmeasurablePictureKeepsTheFullTile() {
        XCTAssertEqual(OptionImageView.pictureWidthRatio(for: .zero), 1)
        XCTAssertEqual(OptionImageView.pictureWidthRatio(for: CGSize(width: 40, height: 0)), 1)
        XCTAssertEqual(OptionImageView.pictureWidthRatio(for: CGSize(width: 0, height: 40)), 1)
    }

    // MARK: - onPictureMissing (the product tile's initial fallback)

    /// A file URL that fails at once: the real load path, no network.
    private func missingFile(_ name: String) -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("aia-missing-\(name)-\(UUID()).png")
    }

    @MainActor
    private func configure(_ view: OptionImageView, _ sources: [URL]) {
        view.configure(sources: sources, side: 40, cornerRadius: 6, pictureCornerRadius: 6, placeholderColor: .gray)
    }

    /// Waits for `count` reports, then a beat more, so a second report would
    /// show up before the assertion instead of after it.
    @MainActor
    private func waitForReports(_ view: OptionImageView, count: Int) async -> Int {
        var reports = 0
        let expectation = expectation(description: "onPictureMissing")
        expectation.expectedFulfillmentCount = count
        view.onPictureMissing = {
            reports += 1
            expectation.fulfill()
        }
        await fulfillment(of: [expectation], timeout: 5)
        try? await Task.sleep(for: .milliseconds(100))
        return reports
    }

    /// Lets the load task start, so a cancel lands mid-flight rather than
    /// before the task ever runs.
    @MainActor
    private func letTheLoadStart() async {
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(1))
    }

    @MainActor
    func testNoSourcesReportTheMissingPictureAtOnce() {
        let view = OptionImageView()
        var missing = 0
        view.onPictureMissing = { missing += 1 }
        configure(view, [])
        XCTAssertEqual(missing, 1)
    }

    @MainActor
    func testEverySourceFailingReportsTheMissingPictureOnce() async {
        let view = OptionImageView()
        var early = 0
        view.onPictureMissing = { early += 1 }
        configure(view, [missingFile("a"), missingFile("b")])
        XCTAssertEqual(early, 0, "not before the load has failed")
        let reports = await waitForReports(view, count: 1)
        XCTAssertEqual(reports, 1, "once, after both sources failed")
    }

    @MainActor
    func testACancelledLoadReportsNothing() async {
        let view = OptionImageView()
        var missing = 0
        view.onPictureMissing = { missing += 1 }
        configure(view, [missingFile("reused")])
        await letTheLoadStart()
        view.prepareForReuse()
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(missing, 0, "a cancelled load is not a missing picture")
    }

    @MainActor
    func testASupersededLoadReportsOnlyForTheCurrentSources() async {
        let view = OptionImageView()
        configure(view, [missingFile("first")])
        await letTheLoadStart()
        configure(view, [missingFile("second")])
        let reports = await waitForReports(view, count: 1)
        XCTAssertEqual(reports, 1, "only the second load's failure counts")
    }
}
