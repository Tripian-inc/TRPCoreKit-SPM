import Foundation
import Testing
@testable import TRPCoreKit

@Suite("Activity Price Format Tests")
struct TRPActivityPriceFormatTests {

    @Test func nilZeroAndNegativeAreFree() {
        #expect(TRPActivityPriceFormat.isFree(nil))
        #expect(TRPActivityPriceFormat.isFree(0))
        #expect(TRPActivityPriceFormat.isFree(-3))
    }

    @Test func nonFiniteValuesAreFree() {
        #expect(TRPActivityPriceFormat.isFree(.nan))
        #expect(TRPActivityPriceFormat.isFree(.infinity))
        #expect(TRPActivityPriceFormat.isFree(-.infinity))
    }

    @Test func positiveFiniteIsNotFree() {
        #expect(!TRPActivityPriceFormat.isFree(0.01))
        #expect(!TRPActivityPriceFormat.isFree(250))
    }
}
