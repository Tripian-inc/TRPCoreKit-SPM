import Foundation
import Testing
@testable import TRPCoreKit

@Suite("Add Plan Listing Added Matcher Tests")
struct AddPlanListingAddedMatcherTests {

    private var prefix: String { TRPCoreKit.shared.provider.activityIdPrefix }

    @Test func activityMatchesPrefixedIdOnAnyDay() {
        let planned = ["2027-01-15": ["x"], "2027-01-16": ["\(prefix)4695_15"]]
        #expect(AddPlanListingAddedMatcher.isActivityPlanned(productId: "4695", in: planned))
    }

    @Test func activityMatchesIgnoringProductTypeSuffix() {
        let planned = ["2027-01-15": ["4695¬TKT"]]
        #expect(AddPlanListingAddedMatcher.isActivityPlanned(productId: "4695", in: planned))
        #expect(AddPlanListingAddedMatcher.isActivityPlanned(productId: "4695¬TKT", in: ["d": ["4695"]]))
    }

    @Test func activityDoesNotMatchOtherProduct() {
        #expect(!AddPlanListingAddedMatcher.isActivityPlanned(productId: "4695", in: ["d": ["46950", "1234"]]))
        #expect(!AddPlanListingAddedMatcher.isActivityPlanned(productId: "4695", in: [:]))
    }

    @Test func poiMatchesExactIdOnAnyDay() {
        let planned = ["d1": ["p1"], "d2": ["p2", "p3"]]
        #expect(AddPlanListingAddedMatcher.isPoiPlanned(poiId: "p3", in: planned))
        #expect(!AddPlanListingAddedMatcher.isPoiPlanned(poiId: "p", in: planned))
    }
}
