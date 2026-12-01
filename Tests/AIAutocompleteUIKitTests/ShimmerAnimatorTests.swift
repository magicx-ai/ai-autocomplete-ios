import UIKit
import XCTest
@testable import AIAutocompleteUIKit

@MainActor
final class ShimmerAnimatorTests: XCTestCase {
    private func makeView() -> UIView {
        UIView(frame: CGRect(x: 0, y: 0, width: 120, height: 20))
    }

    func testStartInstallsMaskAndAnimates() {
        let view = makeView()
        let animator = ShimmerAnimator()

        animator.start(on: view)

        XCTAssertTrue(animator.isAnimating)
        let mask = view.layer.mask
        XCTAssertTrue(mask is CAGradientLayer)
        XCTAssertEqual(mask?.frame, view.bounds)
        XCTAssertEqual(mask?.animationKeys()?.isEmpty, false)
    }

    func testStopRemovesMaskAndAnimation() {
        let view = makeView()
        let animator = ShimmerAnimator()

        animator.start(on: view)
        animator.stop()

        XCTAssertFalse(animator.isAnimating)
        XCTAssertNil(view.layer.mask)
    }

    func testDisabledStartIsNoOp() {
        let view = makeView()
        let animator = ShimmerAnimator()
        animator.isEnabled = false

        animator.start(on: view)

        XCTAssertFalse(animator.isAnimating)
        XCTAssertNil(view.layer.mask)
    }

    func testDisablingTearsDownActiveSweep() {
        let view = makeView()
        let animator = ShimmerAnimator()

        animator.start(on: view)
        XCTAssertNotNil(view.layer.mask)

        animator.isEnabled = false
        animator.start(on: view) // re-evaluated with animations off

        XCTAssertFalse(animator.isAnimating)
        XCTAssertNil(view.layer.mask)
    }

    func testUpdateBoundsResizesMask() {
        let view = makeView()
        let animator = ShimmerAnimator()
        animator.start(on: view)

        let resized = CGRect(x: 0, y: 0, width: 200, height: 30)
        animator.updateBounds(resized)

        XCTAssertEqual(view.layer.mask?.frame, resized)
    }
}
