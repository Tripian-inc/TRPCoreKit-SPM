import Foundation
import Testing
import TRPRestKit
@testable import TRPCoreKit

/// Classification of tour-api product lookup failures into transient and unavailable.
@Suite("Nexus Product Lookup Failure Tests")
struct NexusProductLookupFailureTests {

    private struct UnknownError: Error {}

    private func classify(_ error: Error) -> NexusItineraryBuilder.RemoteLookupFailure {
        NexusItineraryBuilder.RemoteLookupFailure.classify(error)
    }

    private func http(_ code: Int) -> TRPErrors {
        .httpResult(code: code, des: "http \(code)", info: [:])
    }

    @Test("Offline and timeout errors are transient")
    func testConnectivityErrorsAreTransient() {
        #expect(classify(URLError(.notConnectedToInternet)) == .transient)
        #expect(classify(URLError(.timedOut)) == .transient)
        #expect(classify(NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)) == .transient)
        #expect(classify(GeneralError.customMessage("Tours require online connection")) == .transient)
        #expect(classify(UnknownError()) == .transient)
    }

    @Test("Server-side HTTP errors are transient in every error shape")
    func testServerErrorsAreTransient() {
        #expect(classify(NSError(domain: TRPErrors.errorDomain, code: 500)) == .transient)
        #expect(classify(NSError(domain: TRPErrors.errorDomain, code: 503)) == .transient)
        #expect(classify(http(502)) == .transient)
        #expect(classify(http(502) as NSError) == .transient)
        #expect(classify(http(408)) == .transient)
        #expect(classify(http(429)) == .transient)
    }

    @Test("Client HTTP errors are unavailable in every error shape")
    func testClientErrorsAreProductUnavailable() {
        #expect(classify(NSError(domain: TRPErrors.errorDomain, code: 404)) == .unavailable)
        #expect(classify(NSError(domain: TRPErrors.errorDomain, code: 400)) == .unavailable)
        #expect(classify(http(404)) == .unavailable)
        #expect(classify(http(404) as NSError) == .unavailable)
    }

    @Test("Parse and mapping failures are unavailable")
    func testParseFailuresAreProductUnavailable() {
        #expect(classify(TRPErrors.emptyDataOrParserError) == .unavailable)
        #expect(classify(TRPErrors.emptyDataOrParserError as NSError) == .unavailable)
        #expect(classify(TRPErrors.jsonParserError(code: 301)) == .unavailable)
        #expect(classify(TRPErrors.wrongData) == .unavailable)
        #expect(classify(TRPErrors.emptyData) == .unavailable)
        #expect(classify(GeneralError.customMessage(TRPTourRemoteApi.productMappingFailureMessage)) == .unavailable)
    }

    @Test("Token and other TRPErrors follow their error code")
    func testOtherRestErrorsFollowErrorCode() {
        #expect(classify(TRPErrors.refreshTokenInvalid) == .unavailable)
        #expect(classify(TRPErrors.refreshTokenExhausted) == .transient)
        #expect(classify(TRPErrors.undefined) == .transient)
    }

    @Test("HTTP status table")
    func testHttpStatusTable() {
        for status in [408, 429, 500, 599] {
            #expect(NexusItineraryBuilder.RemoteLookupFailure.classify(httpStatus: status) == .transient)
        }
        for status in [400, 401, 404, 499] {
            #expect(NexusItineraryBuilder.RemoteLookupFailure.classify(httpStatus: status) == .unavailable)
        }
    }
}
