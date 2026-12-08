import Foundation
import Testing
@testable import TRPCoreKit

/// `NexusSessionReusePolicy` decisions and the `NexusTokenOwnerStore` persistence behind them.
@Suite("Nexus Session Reuse Tests", .serialized)
struct NexusSessionReuseTests {

    private func decide(owner: String?, id: String?, valid: Bool = true, hasToken: Bool = true) -> NexusSessionReusePolicy.Decision {
        NexusSessionReusePolicy.decide(tokenOwner: owner, uniqueId: id, tokenValid: valid, hasToken: hasToken)
    }

    @Test("Matching owner with a valid present token reuses the session")
    func testMatchingOwnerReuses() {
        #expect(decide(owner: "user-a", id: "user-a") == .reuse)
    }

    @Test("No stored owner requires a login")
    func testNilOwnerLogsIn() {
        #expect(decide(owner: nil, id: "user-a") == .login)
    }

    @Test("A different owner requires a login")
    func testDifferentOwnerLogsIn() {
        #expect(decide(owner: "user-b", id: "user-a") == .login)
    }

    @Test("An empty or missing unique id requires a login")
    func testEmptyUniqueIdLogsIn() {
        #expect(decide(owner: "", id: "") == .login)
        #expect(decide(owner: "user-a", id: nil) == .login)
        #expect(decide(owner: nil, id: nil) == .login)
    }

    @Test("An invalid token requires a login")
    func testInvalidTokenLogsIn() {
        #expect(decide(owner: "user-a", id: "user-a", valid: false) == .login)
    }

    @Test("A missing token requires a login")
    func testNoTokenLogsIn() {
        #expect(decide(owner: "user-a", id: "user-a", hasToken: false) == .login)
    }

    private func withSuite(_ body: () -> Void) {
        let name = "NexusSessionReuseTests.\(UUID().uuidString)"
        let suite = UserDefaults(suiteName: name)!
        let previous = NexusTokenOwnerStore.defaults
        NexusTokenOwnerStore.defaults = suite
        body()
        NexusTokenOwnerStore.defaults = previous
        suite.removePersistentDomain(forName: name)
    }

    @Test("setOwner stores the identity and owner returns it")
    func testSetOwnerStores() {
        withSuite {
            #expect(NexusTokenOwnerStore.owner == nil)
            NexusTokenOwnerStore.setOwner("user-a")
            #expect(NexusTokenOwnerStore.owner == "user-a")
        }
    }

    @Test("setOwner with nil or an empty id removes the stored owner")
    func testSetOwnerNilOrEmptyRemoves() {
        withSuite {
            NexusTokenOwnerStore.setOwner("user-a")
            NexusTokenOwnerStore.setOwner(nil)
            #expect(NexusTokenOwnerStore.owner == nil)
            NexusTokenOwnerStore.setOwner("user-a")
            NexusTokenOwnerStore.setOwner("")
            #expect(NexusTokenOwnerStore.owner == nil)
        }
    }

    @Test("clear removes the stored owner")
    func testClearRemoves() {
        withSuite {
            NexusTokenOwnerStore.setOwner("user-a")
            NexusTokenOwnerStore.clear()
            #expect(NexusTokenOwnerStore.owner == nil)
        }
    }

    private func update(_ id: String = "user-a", latest: Bool = true, ok: Bool = true,
                        response: String? = "token-a", stored: String? = "token-a") -> NexusTokenOwnerStore.OwnerUpdate {
        NexusTokenOwnerStore.ownerUpdate(afterLightLoginOf: id, isLatestLogin: latest, succeeded: ok,
                                         responseToken: response, storedToken: stored)
    }

    @Test("ownerUpdate table")
    func testOwnerUpdateTable() {
        #expect(update(latest: false) == .clear)
        #expect(update(latest: false, ok: false, response: nil) == .clear)
        #expect(update(ok: false, response: nil) == .keep)
        #expect(update() == .set("user-a"))
        #expect(update(response: nil) == .clear)
        #expect(update(response: "token-a", stored: "token-b") == .clear)
        #expect(update(response: "token-a", stored: nil) == .clear)
        #expect(update("") == .clear)
    }

    @Test("apply writes set, clear and keep to the store")
    func testApplyWritesUpdate() {
        withSuite {
            NexusTokenOwnerStore.apply(.set("user-a"))
            #expect(NexusTokenOwnerStore.owner == "user-a")
            NexusTokenOwnerStore.apply(.keep)
            #expect(NexusTokenOwnerStore.owner == "user-a")
            NexusTokenOwnerStore.apply(.clear)
            #expect(NexusTokenOwnerStore.owner == nil)
        }
    }

    @Test("A newer begin makes the older login not latest")
    func testLoginSequenceLatest() {
        let sequence = NexusLoginSequence()
        let first = sequence.begin()
        #expect(sequence.isLatest(first))
        let second = sequence.begin()
        #expect(second != first)
        #expect(!sequence.isLatest(first))
        #expect(sequence.isLatest(second))
    }

    /// Mirrors how a light-login completion applies its result against the shared token store.
    private final class LoginRig {
        let sequence = NexusLoginSequence()
        var storedToken: String?

        func complete(_ login: Int, id: String, ok: Bool, response: String?) {
            let update = NexusTokenOwnerStore.ownerUpdate(afterLightLoginOf: id,
                                                          isLatestLogin: sequence.isLatest(login),
                                                          succeeded: ok,
                                                          responseToken: response,
                                                          storedToken: storedToken)
            NexusTokenOwnerStore.apply(update)
        }
    }

    @Test("Newer login completes first, then the older response overwrites the token: owner ends cleared")
    func testNewerCompletesFirstThenOlderOverwrites() {
        withSuite {
            let rig = LoginRig()
            let a = rig.sequence.begin()
            let b = rig.sequence.begin()
            rig.storedToken = "token-b"
            rig.complete(b, id: "user-b", ok: true, response: "token-b")
            #expect(NexusTokenOwnerStore.owner == "user-b")
            rig.storedToken = "token-a"
            rig.complete(a, id: "user-a", ok: true, response: "token-a")
            #expect(NexusTokenOwnerStore.owner == nil)
        }
    }

    @Test("Older login completes first after a newer one started, then the newer one sets its owner")
    func testOlderCompletesFirstThenNewerSets() {
        withSuite {
            let rig = LoginRig()
            let a = rig.sequence.begin()
            let b = rig.sequence.begin()
            rig.storedToken = "token-a"
            rig.complete(a, id: "user-a", ok: true, response: "token-a")
            #expect(NexusTokenOwnerStore.owner == nil)
            rig.storedToken = "token-b"
            rig.complete(b, id: "user-b", ok: true, response: "token-b")
            #expect(NexusTokenOwnerStore.owner == "user-b")
        }
    }

    @Test("The newer login does not set its owner when the stored token was already overwritten by the older one")
    func testNewerDoesNotSetWhenStoredTokenIsOlders() {
        withSuite {
            let rig = LoginRig()
            _ = rig.sequence.begin()
            let b = rig.sequence.begin()
            rig.storedToken = "token-a"
            rig.complete(b, id: "user-b", ok: true, response: "token-b")
            #expect(NexusTokenOwnerStore.owner != "user-b")
            #expect(NexusTokenOwnerStore.owner == nil)
        }
    }

    @Test("A stale failed login also clears the owner, a latest failed login keeps it")
    func testStaleFailureClearsLatestFailureKeeps() {
        withSuite {
            let rig = LoginRig()
            NexusTokenOwnerStore.setOwner("user-a")
            let a = rig.sequence.begin()
            let b = rig.sequence.begin()
            rig.complete(b, id: "user-b", ok: false, response: nil)
            #expect(NexusTokenOwnerStore.owner == "user-a")
            rig.complete(a, id: "user-a", ok: false, response: nil)
            #expect(NexusTokenOwnerStore.owner == nil)
        }
    }
}
