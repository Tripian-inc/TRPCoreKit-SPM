import XCTest
@testable import TRPCoreKit

/// Who may touch the shared window loader during the open: the splash after it handed the open off, and a timeline
/// that closes after another screen showed the loader. Orderings are built by hand on the real overlay generation.
final class OpeningLoaderOwnershipTests: XCTestCase {

    private final class SplashDelegateSpy: SplashViewControllerDelegate {
        private(set) var completedCount = 0
        func datasFetchCompleted() { completedCount += 1 }
        func datasFetchFailed() {}
    }

    private var overlay = LoaderOverlayGeneration()
    private var appliedSplashRequests = 0

    override func setUp() {
        super.setUp()
        overlay = LoaderOverlayGeneration()
        appliedSplashRequests = 0
    }

    private func applyNewShowRequests(of splash: SplashViewController) {
        while appliedSplashRequests < splash.openingLoaderShowRequests {
            appliedSplashRequests += 1
            overlay.advance()
        }
    }

    func testAShowArrivingDuringTheOpeningFadeLeavesTheOverlayOnScreen() {
        overlay.advance()
        overlay.advance()
        let openingHide = overlay.current

        overlay.advance()

        XCTAssertFalse(overlay.isCurrent(openingHide), "the fade cleanup skips removal, so nothing closes the loader")
    }

    func testSplashAppearingAfterHandingOffTheOpenDoesNotOutliveTheOpeningHide() {
        let splash = SplashViewController()
        let delegate = SplashDelegateSpy()
        splash.delegate = delegate

        splash.viewDidAppear(false)
        applyNewShowRequests(of: splash)
        XCTAssertEqual(splash.openingLoaderShowRequests, 1)

        splash.handOffOpen()
        XCTAssertTrue(splash.hasHandedOffOpen)
        XCTAssertEqual(delegate.completedCount, 1)

        overlay.advance()
        let openingHide = overlay.current

        splash.viewDidAppear(false)
        applyNewShowRequests(of: splash)

        XCTAssertEqual(splash.openingLoaderShowRequests, 1)
        XCTAssertTrue(overlay.isCurrent(openingHide), "the opening hide must still own the overlay and remove it")
    }

    func testSplashShowsTheLoaderOnEachAppearanceBeforeHandingOff() {
        let splash = SplashViewController()

        splash.viewDidAppear(false)
        splash.viewDidAppear(false)

        XCTAssertFalse(splash.hasHandedOffOpen)
        XCTAssertEqual(splash.openingLoaderShowRequests, 2)
    }

    func testClosingTimelineDoesNotOwnTheLoaderAScreenBehindItShowedAfterIt() {
        overlay.advance()
        let timelineGeneration = overlay.current

        overlay.advance()

        XCTAssertFalse(overlay.isCurrent(timelineGeneration))
    }

    func testClosingTimelineOwnsItsLoaderWhenNothingShowedAfterIt() {
        overlay.advance()
        let timelineGeneration = overlay.current

        XCTAssertTrue(overlay.isCurrent(timelineGeneration))
    }
}
