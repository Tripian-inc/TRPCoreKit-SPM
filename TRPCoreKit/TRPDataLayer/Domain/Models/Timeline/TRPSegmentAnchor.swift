//
//  TRPSegmentAnchor.swift
//  TRPCoreKit
//
//  Copyright © 2026 Tripian Inc. All rights reserved.
//

import TRPFoundationKit

/// A booked or reserved activity that a smart recommendation request is planned around.
/// Datetimes are "yyyy-MM-dd HH:mm"; nil fields are left out of the request.
public struct TRPSegmentAnchor {
    public let activityId: String?
    public let title: String?
    public let startDatetime: String
    public let endDatetime: String
    public let coordinate: TRPLocation?

    public init(activityId: String?,
                title: String?,
                startDatetime: String,
                endDatetime: String,
                coordinate: TRPLocation?) {
        self.activityId = activityId
        self.title = title
        self.startDatetime = startDatetime
        self.endDatetime = endDatetime
        self.coordinate = coordinate
    }
}
