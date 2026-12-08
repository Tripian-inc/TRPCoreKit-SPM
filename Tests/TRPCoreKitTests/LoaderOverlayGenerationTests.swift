import Testing
@testable import TRPCoreKit

/// `LoaderOverlayGeneration` invalidates stale hide callbacks.
@Suite("Loader Overlay Generation Tests")
struct LoaderOverlayGenerationTests {

    @Test("Advancing makes the previous generation stale and the current one valid")
    func testAdvanceInvalidatesPrevious() {
        var generation = LoaderOverlayGeneration()
        let old = generation.current
        #expect(generation.isCurrent(old))
        generation.advance()
        #expect(!generation.isCurrent(old))
        #expect(generation.isCurrent(generation.current))
    }
}
