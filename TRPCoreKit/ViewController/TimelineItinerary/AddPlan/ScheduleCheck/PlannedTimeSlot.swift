//
//  PlannedTimeSlot.swift
//  TRPCoreKit
//

import Foundation
import TRPFoundationKit

/// A timed item already on a trip day, as seen by the add-plan schedule check.
/// Only items the timeline overlap rule considers are represented.
public struct PlannedTimeSlot {
    public let id: String
    public let title: String
    public let start: Date
    public let end: Date
    public let coordinate: TRPLocation?

    public init(id: String, title: String, start: Date, end: Date, coordinate: TRPLocation?) {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
        self.coordinate = coordinate
    }
}
