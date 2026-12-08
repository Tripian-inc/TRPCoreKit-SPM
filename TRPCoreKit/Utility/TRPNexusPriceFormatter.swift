//
//  TRPNexusPriceFormatter.swift
//  TRPCoreKit
//
//  Copyright © 2026 Tripian Inc. All rights reserved.
//

import Foundation

/// Locale-independent "<CODE> <body>" price format used by the Nexus host, e.g. "USD $1,234.50"
/// or "EUR 1.234,50\u{00A0}€". The amount is rounded half-up to two decimals on its shortest decimal
/// representation and the decimals are dropped when the fraction is zero.
public enum TRPNexusPriceFormatter {

    private struct Style {
        let prefix: String
        let suffix: String
        let groupingSeparator: String
        let decimalSeparator: String
    }

    /// - Parameters:
    ///   - currency: Currency code; a missing or blank code resolves to `fallbackCurrency`.
    ///   - fallbackCurrency: The SDK's current currency.
    /// - Returns: The formatted price, or an empty string for a non-finite amount.
    public static func format(_ value: Double, currency: String?, fallbackCurrency: String) -> String {
        guard value.isFinite else { return "" }
        let code = resolvedCode(currency, fallbackCurrency: fallbackCurrency)
        let style = style(for: code)
        let body = style.prefix + number(value, style: style) + style.suffix
        return code.isEmpty ? body : "\(code) \(body)"
    }

    static func resolvedCode(_ currency: String?, fallbackCurrency: String) -> String {
        let code = (currency ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved = code.isEmpty ? fallbackCurrency.trimmingCharacters(in: .whitespacesAndNewlines) : code
        return resolved.uppercased()
    }

    private static func style(for code: String) -> Style {
        switch code {
        case "USD", "MXN", "CAD":
            return Style(prefix: "$", suffix: "", groupingSeparator: ",", decimalSeparator: ".")
        case "GBP":
            return Style(prefix: "£", suffix: "", groupingSeparator: ",", decimalSeparator: ".")
        case "EUR":
            return Style(prefix: "", suffix: "\u{00A0}€", groupingSeparator: ".", decimalSeparator: ",")
        default:
            return Style(prefix: "", suffix: "", groupingSeparator: ",", decimalSeparator: ".")
        }
    }

    private static func number(_ value: Double, style: Style) -> String {
        let rounded = roundedDigits(value.magnitude)
        let isZero = rounded.whole == "0" && rounded.fraction == "00"
        let sign = value < 0 && !isZero ? "-" : ""
        let whole = grouped(rounded.whole, separator: style.groupingSeparator)
        guard rounded.fraction != "00" else { return sign + whole }
        return sign + whole + style.decimalSeparator + rounded.fraction
    }

    /// Integer digits and the two fraction digits of a finite, non-negative `magnitude`, rounded half-up
    /// on its shortest decimal representation. Works on the digit string, so no finite amount can overflow.
    static func roundedDigits(_ magnitude: Double) -> (whole: String, fraction: String) {
        let parts = "\(magnitude)".lowercased().split(separator: "e", maxSplits: 1)
        let exponent = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        let mantissa = parts[0].split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let integerText = String(mantissa[0])
        let fractionText = mantissa.count > 1 ? String(mantissa[1]) : ""
        let digits = (integerText + fractionText).compactMap { $0.wholeNumberValue }
        let pointIndex = integerText.count + exponent

        var wholeDigits: [Int]
        var fractionDigits: [Int]
        if pointIndex <= 0 {
            wholeDigits = [0]
            fractionDigits = Array(repeating: 0, count: -pointIndex) + digits
        } else if pointIndex >= digits.count {
            wholeDigits = digits + Array(repeating: 0, count: pointIndex - digits.count)
            fractionDigits = []
        } else {
            wholeDigits = Array(digits[..<pointIndex])
            fractionDigits = Array(digits[pointIndex...])
        }
        fractionDigits += Array(repeating: 0, count: max(0, 3 - fractionDigits.count))

        var kept = wholeDigits + fractionDigits[0..<2]
        if fractionDigits[2] >= 5 {
            var index = kept.count - 1
            while index >= 0 && kept[index] == 9 {
                kept[index] = 0
                index -= 1
            }
            if index >= 0 {
                kept[index] += 1
            } else {
                kept.insert(1, at: 0)
            }
        }

        let fraction = kept.suffix(2).map(String.init).joined()
        let whole = kept.dropLast(2).drop { $0 == 0 }.map(String.init).joined()
        return (whole.isEmpty ? "0" : whole, fraction)
    }

    private static func grouped(_ digits: String, separator: String) -> String {
        var groups: [String] = []
        var remaining = Substring(digits)
        while remaining.count > 3 {
            groups.insert(String(remaining.suffix(3)), at: 0)
            remaining = remaining.dropLast(3)
        }
        groups.insert(String(remaining), at: 0)
        return groups.joined(separator: separator)
    }
}
