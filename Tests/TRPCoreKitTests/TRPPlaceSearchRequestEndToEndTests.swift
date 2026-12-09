import Foundation
import Testing
import TRPFoundationKit
import TRPRestKit
@testable import TRPCoreKit

private final class CapturingURLProtocol: URLProtocol {

    static var capturedURLs: [URL] = []

    override class func canInit(with request: URLRequest) -> Bool {
        return request.url?.host == "maps.googleapis.com"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        return request
    }

    override func startLoading() {
        if let url = request.url {
            CapturingURLProtocol.capturedURLs.append(url)
        }
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }

    override func stopLoading() {}
}

/// Feeds the padded box of `TRPPlaceSearchArea` through `TRPLodgingFirstPlaceSearch.restKitRequest` and reads the `locationrestriction` it would send.
@Suite("Place Search Request End To End Tests", .serialized)
struct TRPPlaceSearchRequestEndToEndTests {

    private func sentRestriction(boundary: [Double]) async throws -> String {
        let box = try #require(TRPPlaceSearchArea.expandedBox(
            southWest: TRPLocation(lat: boundary[1], lon: boundary[3]),
            northEast: TRPLocation(lat: boundary[0], lon: boundary[2]),
            center: nil,
            paddingKm: 50))
        CapturingURLProtocol.capturedURLs = []
        URLProtocol.registerClass(CapturingURLProtocol.self)
        defer {
            URLProtocol.unregisterClass(CapturingURLProtocol.self)
            CapturingURLProtocol.capturedURLs = []
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            TRPLodgingFirstPlaceSearch.restKitRequest(key: "test-key",
                                                      text: "hotel",
                                                      southWest: box.southWest,
                                                      northEast: box.northEast,
                                                      types: []) { _, _ in continuation.resume() }
        }
        let url = try #require(CapturingURLProtocol.capturedURLs.first)
        let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "locationrestriction" })?.value
        return try #require(value)
    }

    private func numbers(_ restriction: String) throws -> [Double] {
        let body = try #require(restriction.components(separatedBy: "rectangle:").last)
        return body.components(separatedBy: CharacterSet(charactersIn: ",|")).compactMap { Double($0) }
    }

    private func expectRectangle(_ restriction: String, _ expected: [Double]) throws {
        #expect(restriction.hasPrefix("rectangle:"))
        let sent = try numbers(restriction)
        #expect(sent.count == 4)
        for (value, wanted) in zip(sent, expected) {
            #expect(abs(value - wanted) < 1e-9)
        }
    }

    @Test func cancunCityBoxIsSentSouthWestThenNorthEast() async throws {
        let restriction = try await sentRestriction(boundary: [21.00333, 21.22368, -86.97879, -86.71992])
        try expectRectangle(restriction, [20.552879549549548, -87.46165588676548, 21.674130450450452, -86.23705411323452])
    }

    @Test func meridianCrossingBoxKeepsWestGreaterThanEast() async throws {
        let restriction = try await sentRestriction(boundary: [-17, -16, 177, -178])
        try expectRectangle(restriction, [-17.45045045045045, 176.53020319245684, -15.54954954954955, -177.53020319245684])
    }

    @Test func halfWorldBoundaryWithEastOneEightyIsSentAsFullWorld() async throws {
        let restriction = try await sentRestriction(boundary: [10, 11, 0, 180])
        try expectRectangle(restriction, [9.549549549549549, -180, 11.450450450450451, 180])
        #expect(restriction.contains(",-180.0|"))
        #expect(restriction.hasSuffix(",180.0"))
    }

    @Test func wideHighLatitudeBoundaryIsSentAsFullWorld() async throws {
        let restriction = try await sentRestriction(boundary: [60, 61, 0, 179.5])
        try expectRectangle(restriction, [59.549549549549546, -180, 61.450450450450454, 180])
        #expect(restriction.contains(",-180.0|"))
        #expect(restriction.hasSuffix(",180.0"))
    }

    @Test func minusAndPlusOneEightyBoundaryIsSentAsFullWorld() async throws {
        let restriction = try await sentRestriction(boundary: [-1, 1, -180, 180])
        try expectRectangle(restriction, [-1.4504504504504505, -180, 1.4504504504504505, 180])
        #expect(restriction.contains(",-180.0|"))
        #expect(restriction.hasSuffix(",180.0"))
    }
}
