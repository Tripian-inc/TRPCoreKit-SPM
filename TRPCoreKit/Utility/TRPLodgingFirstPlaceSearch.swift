//
//  TRPLodgingFirstPlaceSearch.swift
//  TRPCoreKit
//
//  Copyright © 2026 Tripian Inc. All rights reserved.
//

import Foundation
import TRPFoundationKit
import TRPRestKit

/// Address autocomplete that sends a lodging-filtered and an unfiltered request in parallel and
/// lists lodging first. Only the latest search reports back; responses of older searches are dropped.
final class TRPLodgingFirstPlaceSearch {

    typealias AutocompleteRequest = (_ key: String,
                                     _ text: String,
                                     _ southWest: TRPLocation?,
                                     _ northEast: TRPLocation?,
                                     _ types: [String],
                                     _ completion: @escaping (Any?, NSError?) -> Void) -> Void

    static let lodgingTypes = ["lodging"]

    private let request: AutocompleteRequest
    private var generation = 0
    private(set) var isSearching = false

    init(request: @escaping AutocompleteRequest = TRPLodgingFirstPlaceSearch.restKitRequest) {
        self.request = request
    }

    /// Starts a search and drops the result of any search still in flight.
    /// `completion` runs once on the main queue: failure only when both requests failed.
    func search(key: String,
                text: String,
                southWest: TRPLocation?,
                northEast: TRPLocation?,
                completion: @escaping (Result<[TRPGooglePlace], Error>) -> Void) {
        generation += 1
        isSearching = true
        let searchGeneration = generation
        var lodging: Result<[TRPGooglePlace], Error>?
        var unfiltered: Result<[TRPGooglePlace], Error>?

        let finishIfComplete: () -> Void = { [weak self] in
            guard let self = self,
                  searchGeneration == self.generation,
                  let lodging = lodging,
                  let unfiltered = unfiltered else { return }
            self.isSearching = false
            completion(Self.combine(lodging: lodging, unfiltered: unfiltered, id: \.id))
        }

        request(key, text, southWest, northEast, Self.lodgingTypes) { data, error in
            let result = Self.result(data: data, error: error)
            DispatchQueue.main.async {
                lodging = result
                finishIfComplete()
            }
        }
        request(key, text, southWest, northEast, []) { data, error in
            let result = Self.result(data: data, error: error)
            DispatchQueue.main.async {
                unfiltered = result
                finishIfComplete()
            }
        }
    }

    /// Drops the result of the search in flight, if any.
    func cancel() {
        generation += 1
        isSearching = false
    }

    /// Lodging results in their API order, then the unfiltered results whose id is not listed yet.
    /// A failed side counts as empty; the result is a failure only when both sides failed.
    static func combine<Place>(lodging: Result<[Place], Error>,
                               unfiltered: Result<[Place], Error>,
                               id: KeyPath<Place, String>) -> Result<[Place], Error> {
        switch (lodging, unfiltered) {
        case (.failure, .failure(let error)):
            return .failure(error)
        default:
            let lodgingPlaces = (try? lodging.get()) ?? []
            let unfilteredPlaces = (try? unfiltered.get()) ?? []
            return .success(merge(lodgingPlaces, unfilteredPlaces, id: id))
        }
    }

    static func merge<Place>(_ lodging: [Place], _ unfiltered: [Place], id: KeyPath<Place, String>) -> [Place] {
        var listedIds = Set(lodging.map { $0[keyPath: id] })
        var merged = lodging
        for place in unfiltered where listedIds.insert(place[keyPath: id]).inserted {
            merged.append(place)
        }
        return merged
    }

    private static func result(data: Any?, error: NSError?) -> Result<[TRPGooglePlace], Error> {
        if let error = error {
            return .failure(error)
        }
        return .success(data as? [TRPGooglePlace] ?? [])
    }

    /// Sends `southWest` and `northEast` to Google as `rectangle:south,west|north,east`; RestKit writes its `boundaryNE`
    /// argument first and its `boundarySW` argument second.
    static func restKitRequest(key: String,
                               text: String,
                               southWest: TRPLocation?,
                               northEast: TRPLocation?,
                               types: [String],
                               completion: @escaping (Any?, NSError?) -> Void) {
        TRPRestKit().googleAutoComplete(key: key,
                                        text: text,
                                        boundarySW: northEast,
                                        boundaryNE: southWest,
                                        types: types,
                                        completion: completion)
    }
}
