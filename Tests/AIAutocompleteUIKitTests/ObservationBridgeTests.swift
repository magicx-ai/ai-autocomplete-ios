import Observation
import XCTest
@testable import AIAutocompleteUIKit

@Observable
@MainActor
private final class ObservableStub {
    var x = 0
    var y = 0
}

@MainActor
final class ObservationBridgeTests: XCTestCase {
    /// Reference counter mutated from the render closure (both on the main actor).
    private final class Counter {
        var count = 0
    }

    func testInitialRenderRunsSynchronously() {
        let model = ObservableStub()
        let bridge = ObservationBridge()
        let counter = Counter()

        bridge.start { counter.count += 1; _ = model.x }

        XCTAssertEqual(counter.count, 1)
        bridge.cancel()
    }

    func testReRendersOnChangeAndPerpetuates() async {
        let model = ObservableStub()
        let bridge = ObservationBridge()
        let counter = Counter()

        bridge.start { counter.count += 1; _ = model.x }
        XCTAssertEqual(counter.count, 1)

        model.x = 1
        await settle()
        XCTAssertEqual(counter.count, 2)

        // Tracking re-armed after the first re-render — a second change fires too.
        model.x = 2
        await settle()
        XCTAssertEqual(counter.count, 3)

        bridge.cancel()
    }

    func testOnlyTracksAccessedProperties() async {
        let model = ObservableStub()
        let bridge = ObservationBridge()
        let counter = Counter()

        bridge.start { counter.count += 1; _ = model.x } // reads x, not y
        XCTAssertEqual(counter.count, 1)

        model.y = 99
        await settle()
        XCTAssertEqual(counter.count, 1) // y wasn't read → no re-render

        bridge.cancel()
    }

    func testCancelStopsReRendering() async {
        let model = ObservableStub()
        let bridge = ObservationBridge()
        let counter = Counter()

        bridge.start { counter.count += 1; _ = model.x }
        bridge.cancel()

        model.x = 1
        await settle()
        XCTAssertEqual(counter.count, 1)
    }

    private func settle() async {
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(20))
    }
}
