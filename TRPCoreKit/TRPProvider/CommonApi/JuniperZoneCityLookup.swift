//
//  JuniperZoneCityLookup.swift
//  TRPProvider
//
//  Copyright © 2026 Tripian Inc. All rights reserved.
//

import Foundation
import TRPRestKit

/// Maps a Juniper zone to a Tripian city id through `/juniper_cities/{zoneId}` while reading the HTTP status
/// and the raw body. Every request completes exactly once on the main queue: with the city id (0 when the zone
/// has no city), or with an error `NexusItineraryBuilder.RemoteLookupFailure` classifies.
struct JuniperZoneCityLookup {
    typealias Transport = (URLRequest, @escaping (Data?, URLResponse?, Error?) -> Void) -> Void

    var host: String = TripianCommonApi.shared.apiUrl
    var transport: Transport = { request, completion in
        URLSession.shared.dataTask(with: request, completionHandler: completion).resume()
    }

    func cityId(forZone zoneId: String, completion: @escaping (Result<Int, Error>) -> Void) {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = "/juniper_cities/\(zoneId)"
        guard let url = components.url else {
            DispatchQueue.main.async { completion(.failure(URLError(.badURL))) }
            return
        }
        transport(URLRequest(url: url)) { data, response, error in
            let result = Self.result(data: data, response: response, error: error)
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// Maps a raw response. A 2xx JSON object whose `data` is an integer > 0 → that id; 204, or a 2xx JSON
    /// object whose `data` is null or an integer ≤ 0 → 0; any other 2xx body (no `data` key, `data` of another
    /// type, non-object root, empty or unparsable) → `URLError(.cannotParseResponse)`; any other HTTP status →
    /// an NSError in `TRPErrors.errorDomain` whose code is the status; a transport error as is.
    static func result(data: Data?, response: URLResponse?, error: Error?) -> Result<Int, Error> {
        if let error = error {
            return .failure(error)
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else {
            return .failure(URLError(.badServerResponse))
        }
        guard (200...299).contains(status) else {
            return .failure(NSError(domain: TRPErrors.errorDomain, code: status))
        }
        if status == 204 {
            return .success(0)
        }
        guard let data = data, !data.isEmpty,
              let root = (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) as? [String: Any],
              let value = root["data"] else {
            return .failure(URLError(.cannotParseResponse))
        }
        if value is NSNull {
            return .success(0)
        }
        guard let cityId = (try? JSONDecoder().decode(Envelope.self, from: data))?.data else {
            return .failure(URLError(.cannotParseResponse))
        }
        return .success(max(cityId, 0))
    }

    private struct Envelope: Decodable {
        let data: Int
    }
}
