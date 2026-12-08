//
//  NexusSessionReuse.swift
//  TRPCoreKit
//
//  Lets a Nexus open reuse the stored session when it already belongs to the incoming identity.
//

import Foundation

/// Remembers which light-login identity the stored token belongs to, in UserDefaults like `NexusTripStore`.
enum NexusTokenOwnerStore {

    static let key = "nexus_token_owner_identity"

    static var defaults: UserDefaults = .standard

    static var owner: String? {
        let value = defaults.string(forKey: key)
        return (value?.isEmpty == false) ? value : nil
    }

    static func setOwner(_ uniqueId: String?) {
        if let uniqueId, !uniqueId.isEmpty {
            defaults.set(uniqueId, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    static func clear() {
        defaults.removeObject(forKey: key)
    }

    enum OwnerUpdate: Equatable {
        case set(String)
        case clear
        case keep
    }

    /// What a finished light login of `uniqueId` does to the owner record. A completion whose login is no longer
    /// the latest may have overwritten the stored token with an older identity's, so it clears the record; the
    /// latest successful one sets it only when the stored token is the one it returned.
    /// - Parameters:
    ///   - isLatestLogin: no other login started after this one.
    ///   - responseToken: the id token this login returned; nil when it failed or returned none.
    ///   - storedToken: the id token stored now.
    static func ownerUpdate(afterLightLoginOf uniqueId: String,
                            isLatestLogin: Bool,
                            succeeded: Bool,
                            responseToken: String?,
                            storedToken: String?) -> OwnerUpdate {
        guard isLatestLogin else { return .clear }
        guard succeeded else { return .keep }
        guard let responseToken, responseToken == storedToken, !uniqueId.isEmpty else { return .clear }
        return .set(uniqueId)
    }

    static func apply(_ update: OwnerUpdate) {
        switch update {
        case .set(let uniqueId):
            setOwner(uniqueId)
        case .clear:
            clear()
        case .keep:
            break
        }
    }
}

/// Numbers logins so a completion can tell whether a newer login started after it.
final class NexusLoginSequence {
    private let lock = NSLock()
    private var latest = 0

    /// Starts a login and returns its number.
    func begin() -> Int {
        lock.lock()
        defer { lock.unlock() }
        latest += 1
        return latest
    }

    func isLatest(_ login: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return login == latest
    }
}

/// Decides whether a Nexus open may skip the blocking light login. Pure, no I/O.
enum NexusSessionReusePolicy {

    enum Decision: Equatable {
        /// The stored token is valid and belongs to the incoming identity: proceed and refresh the login in the background.
        case reuse
        /// Log in before any authorized request goes out.
        case login
    }

    static func decide(tokenOwner: String?, uniqueId: String?, tokenValid: Bool, hasToken: Bool) -> Decision {
        guard let uniqueId, !uniqueId.isEmpty,
              let tokenOwner, tokenOwner == uniqueId,
              tokenValid, hasToken else {
            return .login
        }
        return .reuse
    }
}
