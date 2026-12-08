//
//  TRPUserTripRemoteApi.swift
//  TRPDataLayer
//
//  Created by Evren Yaşar on 29.07.2020.
//  Copyright © 2020 Tripian Inc. All rights reserved.
//

import Foundation
import TRPRestKit
final public class TRPUserTimelineRemoteApi: UserTimelineRemoteApi {

    public init() {}
    
    public func fetchTimeline(to: String, completion: @escaping (UserTimelineResultsValue) -> Void) {
        TRPRestKit().userTimelines(to: to) { (result, error, pagination) in
            if let error = error {
                completion(.failure(error))
                return
            }
            if let result = result as? [TRPTimelineModel] {
                let converted = TimelineMapper().map(result)
                completion(.success(converted))
            }
        }
    }
    
    /// TRPRestKit request behind `fetchTimeline(from:)`, injectable for tests.
    var getUpcomingTimelines: (String, @escaping TRPRestKit.CompletionHandlerWithPagination) -> Void = { from, completion in
        TRPRestKit().userTimelines(from: from, completion: completion)
    }

    /// Fetches the timelines starting from `from` and completes at most once, never twice: the first TRPRestKit
    /// callback wins (a single request, no paging), and a response that is not a timeline list fails with
    /// `TRPErrors.emptyDataOrParserError`.
    public func fetchTimeline(from: String, completion: @escaping (UserTimelineResultsValue) -> Void) {
        let complete = SingleCompletion(completion)
        getUpcomingTimelines(from) { (result, error, _) in
            if let error = error {
                complete(.failure(error))
                return
            }
            guard let result = result as? [TRPTimelineModel] else {
                complete(.failure(TRPErrors.emptyDataOrParserError))
                return
            }
            complete(.success(TimelineMapper().map(result)))
        }
    }
    
    
    public func deleteTimeline(tripHash: String, completion: @escaping (UserTimelineDeleteResult) -> Void) {
        TRPRestKit().deleteTimeline(hash: tripHash) { (result, error) in
            if let error = error {
                completion(.failure(error))
                return
            }
//            if let result = result as? TRPDeleteUserTripInfo {
                completion(.success(true))
//            } else {
//                completion(.success(false))
//            }
        }
    }
}
