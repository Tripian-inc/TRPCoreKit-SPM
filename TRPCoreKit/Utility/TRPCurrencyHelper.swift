//
//  TRPCurrencyHelper.swift
//  TRPCoreKit
//
//  Created by Cem Çaygöz on 03.03.2026.
//  Copyright © 2026 Tripian Inc. All rights reserved.
//

import Foundation

/// Centralized currency formatting utility.
/// Provides locale-aware currency formatting with proper symbol placement.
public struct TRPCurrencyHelper {

    // MARK: - Shared Formatter

    private static let formatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        return formatter
    }()

    // MARK: - Public Methods

    /// Format a floating point value with currency code
    /// - Parameters:
    ///   - value: The price value (Float or Double)
    ///   - currency: The currency code (e.g., "USD", "EUR", "TRY")
    /// - Returns: Formatted price string (e.g., "$45.00", "45,00 €")
    public static func formatPrice<T: BinaryFloatingPoint>(_ value: T, currency: String) -> String {
        return formatPrice(Double(value), currency: currency, provider: TRPCoreKit.shared.provider)
    }

    /// Format an integer value with currency code
    /// - Parameters:
    ///   - value: The price value (Int)
    ///   - currency: The currency code (e.g., "USD", "EUR", "TRY")
    /// - Returns: Formatted price string (e.g., "$45.00", "45,00 €")
    public static func formatPrice<T: BinaryInteger>(_ value: T, currency: String) -> String {
        return formatPrice(Double(value), currency: currency)
    }

    /// The currency to show for a price that may carry none: the given code when present, otherwise
    /// the SDK currency for providers using the currency-code format and `legacyDefault` for the others.
    public static func displayCurrency(_ currency: String?, legacyDefault: String) -> String {
        return displayCurrency(currency, legacyDefault: legacyDefault, provider: TRPCoreKit.shared.provider)
    }

    /// Label of a price-range filter bound in the SDK currency.
    public static func priceFilterLabel(_ value: Int) -> String {
        return priceFilterLabel(value, provider: TRPCoreKit.shared.provider)
    }

    static func displayCurrency(_ currency: String?, legacyDefault: String, provider: TripianProvider) -> String {
        if let currency = currency {
            return currency
        }
        return provider.usesCurrencyCodePriceFormat ? TRPCoreKit.getCurrency() : legacyDefault
    }

    static func priceFilterLabel(_ value: Int, provider: TripianProvider) -> String {
        guard provider.usesCurrencyCodePriceFormat else {
            return "\(value)€"
        }
        return formatPrice(Double(value), currency: TRPCoreKit.getCurrency(), provider: provider)
    }

    static func formatPrice(_ doubleValue: Double, currency: String, provider: TripianProvider) -> String {
        if provider.usesCurrencyCodePriceFormat {
            return TRPNexusPriceFormatter.format(doubleValue, currency: currency, fallbackCurrency: TRPCoreKit.getCurrency())
        }
        formatter.currencyCode = currency

        if let formattedPrice = formatter.string(from: NSNumber(value: doubleValue)) {
            return formattedPrice
        }
        return "\(currency) \(String(format: "%.2f", doubleValue))"
    }
}
