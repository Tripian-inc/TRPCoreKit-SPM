import Foundation
import Testing
@testable import TRPCoreKit

private func fmt(_ value: Double, _ currency: String?, fallback: String = "USD") -> String {
    TRPNexusPriceFormatter.format(value, currency: currency, fallbackCurrency: fallback)
}

@Suite("Nexus Price Formatter Tests")
struct TRPNexusPriceFormatterTests {

    @Test func usdWithGroupingAndTwoDecimals() { #expect(fmt(1234.5, "USD") == "USD $1,234.50") }
    @Test func eurUsesDotGroupingCommaDecimalAndSuffix() { #expect(fmt(1234, "EUR") == "EUR 1.234\u{00A0}€") }
    @Test func eurWithFraction() { #expect(fmt(1234.5, "EUR") == "EUR 1.234,50\u{00A0}€") }
    @Test func roundsHalfUpOnShortestRepresentation() {
        #expect(fmt(1.005, "USD") == "USD $1.01")
        #expect(fmt(2.675, "USD") == "USD $2.68")
    }
    @Test func roundingCarriesIntoWholeAmount() { #expect(fmt(99.999, "USD") == "USD $100") }
    @Test func gbpUsesPoundPrefix() { #expect(fmt(1500.25, "GBP") == "GBP £1,500.25") }
    @Test func mxnAndCadUseDollarPrefix() {
        #expect(fmt(10, "MXN") == "MXN $10")
        #expect(fmt(10.5, "CAD") == "CAD $10.50")
    }
    @Test func unknownCodeHasNoSymbol() { #expect(fmt(1234567.8, "JPY") == "JPY 1,234,567.80") }
    @Test func codeIsTrimmedAndUppercased() { #expect(fmt(5, "  usd ") == "USD $5") }
    @Test func nilAndBlankCodeUseFallback() {
        #expect(fmt(5, nil, fallback: "eur") == "EUR 5\u{00A0}€")
        #expect(fmt(5, "", fallback: "GBP") == "GBP £5")
        #expect(fmt(5, "   ", fallback: "GBP") == "GBP £5")
    }
    @Test func nonFiniteValuesGiveEmptyString() {
        #expect(fmt(.nan, "USD") == "")
        #expect(fmt(.infinity, "USD") == "")
        #expect(fmt(-.infinity, "USD") == "")
    }
    @Test func zeroHasNoDecimals() { #expect(fmt(0, "USD") == "USD $0") }
    @Test func negativeValueKeepsSignAfterPrefixAndRoundsAwayFromZero() {
        #expect(fmt(-5, "USD") == "USD $-5")
        #expect(fmt(-2.675, "USD") == "USD $-2.68")
        #expect(fmt(-1234.5, "EUR") == "EUR -1.234,50\u{00A0}€")
    }
    @Test func smallFractionPadsToTwoDigits() { #expect(fmt(0.05, "USD") == "USD $0.05") }
    @Test func veryLargeAmountsDoNotOverflow() {
        #expect(fmt(1e15, "USD") == "USD $1,000,000,000,000,000")
        #expect(fmt(1e18, "USD") == "USD $1,000,000,000,000,000,000")
        #expect(fmt(-1e18, "EUR") == "EUR -1.000.000.000.000.000.000\u{00A0}€")
        #expect(fmt(123456789012345.67, "USD") == "USD $123,456,789,012,345.67")
    }
    @Test func greatestFiniteMagnitudeFormatsWithoutCrash() {
        let text = fmt(.greatestFiniteMagnitude, "USD")
        #expect(text.hasPrefix("USD $179,769,313,486,231,570"))
        #expect(!text.contains("."))
        #expect(text.filter(\.isNumber).count == 309)
    }
    @Test func tinyAmountsRoundToZeroWithoutSign() {
        #expect(fmt(5e-324, "USD") == "USD $0")
        #expect(fmt(-0.004, "USD") == "USD $0")
        #expect(fmt(0.005, "USD") == "USD $0.01")
        #expect(fmt(5e-05, "USD") == "USD $0")
    }
}
