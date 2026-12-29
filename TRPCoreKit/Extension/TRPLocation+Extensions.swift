//
//  TRPLocation+Extensions.swift
//  TRPCoreKit
//

import Foundation
import TRPFoundationKit

extension TRPLocation {
    /// True when the coordinate carries no usable position: either both lat/lon are
    /// the `(0, 0)` sentinel used by the data layer for "missing", or the values are
    /// non-finite (NaN / infinity).
    public var isMissingOrZero: Bool {
        return (lat == 0 && lon == 0) || !lat.isFinite || !lon.isFinite
    }

    /// True for a real position: finite, within the latitude/longitude ranges and with neither axis exactly 0,
    /// because a missing axis is stored as 0.
    var isRealPosition: Bool {
        return !isMissingOrZero
            && lat != 0 && lon != 0
            && (-90...90).contains(lat)
            && (-180...180).contains(lon)
    }
}
