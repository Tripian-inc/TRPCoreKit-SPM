//
//  AddPlanFailureMessage.swift
//  TRPCoreKit
//
//  Copyright © 2026 Tripian Inc. All rights reserved.
//

import Foundation
import TRPRestKit

/// Raised by the add-plan flows when the requested start is already behind the city's clock; nothing is sent.
struct AddPlanStartInPastError: LocalizedError {
    var errorDescription: String? {
        AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.pastTimesUnavailable)
    }
}

/// What the user is shown when an add-plan create or edit fails.
///
/// Client-side validation keeps its own text; every backend or network failure is shown as the generic error text.
enum AddPlanFailureMessage: Equatable {
    /// Token refresh failed; the original error is handed on untouched so the SDK's auth handling applies.
    case authenticationFailure
    /// The requested start is already behind the city's clock.
    case startInPast
    /// A validation message written by the add-plan flow itself, shown as is.
    case validation(String)
    /// A backend or network failure, shown as the generic error text.
    case generic

    /// Domain of the localized validation errors the add-plan time selection raises before anything is sent.
    static let validationErrorDomain = "AddPlanTimeSelection"

    static func resolve(_ error: Error) -> AddPlanFailureMessage {
        if error is AddPlanStartInPastError {
            return .startInPast
        }
        if let presentable = error as? AddPlanPresentableError {
            return .validation(presentable.message)
        }
        if case .refreshTokenError? = error as? TRPErrors {
            return .authenticationFailure
        }
        let nsError = error as NSError
        if nsError.domain == validationErrorDomain {
            return .validation(nsError.localizedDescription)
        }
        return .generic
    }

    /// Localized text for the alert; nil for `.authenticationFailure`, which is not shown as an alert.
    var text: String? {
        switch self {
        case .authenticationFailure:
            return nil
        case .startInPast:
            return AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.pastTimesUnavailable)
        case .validation(let message):
            return message
        case .generic:
            return TimelineLocalizationKeys.localized(TimelineLocalizationKeys.errorSomethingWentWrong)
        }
    }

    /// Text for screens that show a failure themselves instead of through `viewModel(error:)`; never empty for a backend failure.
    static func displayText(for error: Error) -> String {
        resolve(error).text ?? AddPlanFailureMessage.generic.text ?? ""
    }

    /// The error to hand to `ViewModelDelegate.viewModel(error:)`: the original one for an auth failure
    /// so the teardown path still triggers, or one already mapped, otherwise one whose description is the mapped text.
    static func presentableError(for error: Error) -> Error {
        if error is AddPlanPresentableError {
            return error
        }
        let message = resolve(error)
        guard let text = message.text else { return error }
        return AddPlanPresentableError(underlying: error, message: text)
    }
}

/// An add-plan failure carrying user-facing text while keeping the underlying error's code for analytics.
struct AddPlanPresentableError: LocalizedError, CustomNSError {
    let underlying: Error
    let message: String

    var errorDescription: String? { message }

    var errorCode: Int { (underlying as NSError).code }
}
