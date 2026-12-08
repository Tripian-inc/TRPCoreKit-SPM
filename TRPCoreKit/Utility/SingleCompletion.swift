//
//  SingleCompletion.swift
//  TRPCoreKit
//
//  Copyright © 2026 Tripian Inc. All rights reserved.
//

import Foundation

/// Delivers only the first call of a completion and drops every later one; safe from any thread.
/// `expire(after:with:)` races a fallback value against the real answer under the same rule.
final class SingleCompletion<Value> {
    private let lock = NSLock()
    private var completion: ((Value) -> Void)?

    init(_ completion: @escaping (Value) -> Void) {
        self.completion = completion
    }

    func callAsFunction(_ value: Value) {
        lock.lock()
        let pending = completion
        completion = nil
        lock.unlock()
        pending?(value)
    }

    func expire(after timeout: TimeInterval, with value: Value) {
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout) { [self] in
            self(value)
        }
    }
}
