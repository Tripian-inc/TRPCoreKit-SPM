import Foundation
import Testing
import TRPRestKit
@testable import TRPCoreKit

@Suite("Add Plan Failure Message Tests")
struct AddPlanFailureMessageTests {

    private var somethingWentWrong: String {
        TimelineLocalizationKeys.localized(TimelineLocalizationKeys.errorSomethingWentWrong)
    }

    private var pastTimesUnavailable: String {
        AddPlanLocalizationKeys.localized(AddPlanLocalizationKeys.pastTimesUnavailable)
    }

    @Test func onlyRefreshTokenErrorIsAnAuthenticationFailure() {
        #expect(AddPlanFailureMessage.resolve(TRPErrors.refreshTokenError) == .authenticationFailure)
        #expect(AddPlanFailureMessage.resolve(TRPErrors.refreshTokenInvalid) == .generic)
        #expect(AddPlanFailureMessage.resolve(TRPErrors.refreshTokenExhausted) == .generic)
        #expect(AddPlanFailureMessage.authenticationFailure.text == nil)
    }

    @Test func authenticationFailureKeepsOriginalErrorForTeardown() {
        let presentable = AddPlanFailureMessage.presentableError(for: TRPErrors.refreshTokenError)
        guard case .refreshTokenError? = presentable as? TRPErrors else {
            Issue.record("Expected the original refreshTokenError, got \(presentable)")
            return
        }
    }

    @Test(arguments: [302, 400, 403, 404, 500, 599])
    func httpFailuresAreGeneric(_ code: Int) {
        let error = TRPErrors.httpResult(code: code, des: "Forbidden", info: [:])
        #expect(AddPlanFailureMessage.resolve(error) == .generic)
        #expect(AddPlanFailureMessage.generic.text == somethingWentWrong)
    }

    @Test func otherTRPErrorsAreGeneric() {
        #expect(AddPlanFailureMessage.resolve(TRPErrors.someThingWronk("boom")) == .generic)
    }

    @Test func networkAndForeignNSErrorsAreGeneric() {
        let offline = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet,
                              userInfo: [NSLocalizedDescriptionKey: "Offline"])
        let foreign = NSError(domain: "anything", code: 42, userInfo: [NSLocalizedDescriptionKey: "Other"])
        let http = NSError(domain: "anything", code: 503, userInfo: nil)
        #expect(AddPlanFailureMessage.resolve(offline) == .generic)
        #expect(AddPlanFailureMessage.resolve(foreign) == .generic)
        #expect(AddPlanFailureMessage.resolve(http) == .generic)
        #expect(AddPlanFailureMessage.displayText(for: URLError(.timedOut)) == somethingWentWrong)
    }

    @Test func validationDomainNSErrorKeepsItsMessage() {
        #expect(AddPlanFailureMessage.validationErrorDomain == "AddPlanTimeSelection")
        let error = NSError(domain: AddPlanFailureMessage.validationErrorDomain, code: -1,
                            userInfo: [NSLocalizedDescriptionKey: "Pick a date"])
        #expect(AddPlanFailureMessage.resolve(error) == .validation("Pick a date"))
        #expect(AddPlanFailureMessage.displayText(for: error) == "Pick a date")
    }

    @Test func presentableErrorsResolveToTheirMessage() {
        let wrapped = AddPlanPresentableError(underlying: NSError(domain: "x", code: 7, userInfo: nil), message: "Mapped")
        #expect(AddPlanFailureMessage.resolve(wrapped) == .validation("Mapped"))
    }

    @Test func startInPastResolvesToPastTimesText() {
        #expect(AddPlanFailureMessage.resolve(AddPlanStartInPastError()) == .startInPast)
        #expect(AddPlanFailureMessage.startInPast.text == pastTimesUnavailable)
        #expect(AddPlanStartInPastError().localizedDescription == pastTimesUnavailable)
    }

    @Test func backendFailureIsPresentedAsGenericText() {
        let error = TRPErrors.httpResult(code: 403, des: "Forbidden", info: [:])
        let presentable = AddPlanFailureMessage.presentableError(for: error)
        #expect(presentable.localizedDescription == somethingWentWrong)
        #expect(!(presentable is TRPErrors))
    }

    @Test func presentableErrorKeepsUnderlyingCode() {
        let error = NSError(domain: "anything", code: 403, userInfo: nil)
        let presentable = AddPlanFailureMessage.presentableError(for: error)
        #expect((presentable as NSError).code == 403)
    }

    @Test func alreadyPresentableErrorIsReturnedUnchanged() {
        let wrapped = AddPlanPresentableError(underlying: NSError(domain: "x", code: 7, userInfo: nil), message: "Mapped")
        let presentable = AddPlanFailureMessage.presentableError(for: wrapped)
        #expect((presentable as? AddPlanPresentableError)?.message == "Mapped")
        #expect((presentable as NSError).code == 7)
    }

    @Test func startInPastIsPresentedWithPastTimesText() {
        let presentable = AddPlanFailureMessage.presentableError(for: AddPlanStartInPastError())
        #expect(presentable.localizedDescription == pastTimesUnavailable)
    }

    @Test func presentableTextIsNeverEmptyForShownFailures() {
        let failures: [Error] = [
            AddPlanStartInPastError(),
            TRPErrors.httpResult(code: 403, des: "", info: [:]),
            NSError(domain: "x", code: 1, userInfo: [NSLocalizedDescriptionKey: ""]),
            NSError(domain: "x", code: 1, userInfo: nil)
        ]
        for failure in failures {
            #expect(!AddPlanFailureMessage.presentableError(for: failure).localizedDescription.isEmpty)
            #expect(!AddPlanFailureMessage.displayText(for: failure).isEmpty)
        }
    }
}
