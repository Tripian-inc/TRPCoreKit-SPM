import Foundation
import Testing
@testable import TRPCoreKit

private func legacy(_ value: Double, _ currency: String) -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .currency
    formatter.currencyCode = currency
    return formatter.string(from: NSNumber(value: value)) ?? "\(currency) \(String(format: "%.2f", value))"
}

@Suite("Currency Helper Tests", .serialized)
struct TRPCurrencyHelperTests {

    private func withSDKCurrency(_ code: String, _ body: () -> Void) {
        let previous = TRPCoreKit.getCurrency()
        TRPCoreKit.changeCurrency(code)
        defer { TRPCoreKit.changeCurrency(previous) }
        body()
    }

    @Test func nexusFormatPriceUsesNexusFormat() {
        #expect(TRPCurrencyHelper.formatPrice(1234.5, currency: "USD", provider: .nexus) == "USD $1,234.50")
    }

    @Test func nexusFormatPriceBlankCurrencyUsesSDKCurrency() {
        withSDKCurrency("GBP") {
            #expect(TRPCurrencyHelper.formatPrice(10, currency: "", provider: .nexus) == "GBP £10")
        }
    }

    @Test func nexusDisplayCurrencyReturnsGivenCurrency() {
        #expect(TRPCurrencyHelper.displayCurrency("CAD", legacyDefault: "EUR", provider: .nexus) == "CAD")
    }

    @Test func nexusDisplayCurrencyFallsBackToSDKCurrency() {
        withSDKCurrency("MXN") {
            #expect(TRPCurrencyHelper.displayCurrency(nil, legacyDefault: "EUR", provider: .nexus) == "MXN")
        }
    }

    @Test func nexusPriceFilterLabelUsesSDKCurrency() {
        withSDKCurrency("USD") {
            #expect(TRPCurrencyHelper.priceFilterLabel(50, provider: .nexus) == "USD $50")
        }
        withSDKCurrency("EUR") {
            #expect(TRPCurrencyHelper.priceFilterLabel(50, provider: .nexus) == "EUR 50\u{00A0}€")
        }
    }

    @Test func legacyProvidersKeepLegacyBehaviourAfterSDKCurrencyChange() {
        withSDKCurrency("MXN") {
            #expect(TRPCurrencyHelper.displayCurrency(nil, legacyDefault: "EUR", provider: .civitatis) == "EUR")
            #expect(TRPCurrencyHelper.displayCurrency(nil, legacyDefault: "USD", provider: .getYourGuide) == "USD")
            #expect(TRPCurrencyHelper.displayCurrency("TRY", legacyDefault: "EUR", provider: .civitatis) == "TRY")
            for provider in [TripianProvider.civitatis, .getYourGuide] {
                #expect(TRPCurrencyHelper.priceFilterLabel(75, provider: provider) == "75€")
                #expect(TRPCurrencyHelper.formatPrice(45.5, currency: "EUR", provider: provider) == legacy(45.5, "EUR"))
                #expect(TRPCurrencyHelper.formatPrice(1234.0, currency: "USD", provider: provider) == legacy(1234.0, "USD"))
            }
        }
    }
}
