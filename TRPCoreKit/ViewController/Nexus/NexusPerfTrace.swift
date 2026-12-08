//
//  NexusPerfTrace.swift
//  TRPCoreKit
//
//  DEBUG-only timing of a Nexus open, printed as `[NexusSDK][perf] <event> t+<ms>`.
//

import Foundation

/// Prints the milliseconds elapsed since the current Nexus open started. Release builds compile it to no-ops.
enum NexusPerfTrace {

    #if DEBUG
    private static let lock = NSLock()
    private static var startedAt: TimeInterval?
    private static var markedOnce: Set<String> = []
    #endif

    /// Starts a new open: the clock restarts and every once-only event may print again.
    static func start() {
        #if DEBUG
        lock.lock()
        startedAt = ProcessInfo.processInfo.systemUptime
        markedOnce = []
        lock.unlock()
        mark("flow start")
        #endif
    }

    /// Prints `event` when an open is being traced; with `once`, only its first occurrence per open prints.
    static func mark(_ event: String, once: Bool = false) {
        #if DEBUG
        lock.lock()
        guard let startedAt, !once || markedOnce.insert(event).inserted else {
            lock.unlock()
            return
        }
        let elapsedMs = Int((ProcessInfo.processInfo.systemUptime - startedAt) * 1000)
        lock.unlock()
        print("[NexusSDK][perf] \(event) t+\(elapsedMs)")
        #endif
    }
}
