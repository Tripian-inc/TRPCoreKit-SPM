//
//  TRPLoginHelper.swift
//  TRPCoreKit
//
//  Created by Cem Çaygöz on 13.08.2025.
//

import TRPRestKit
import UIKit

class TRPLoginHelper {
    public static var shared: TRPLoginHelper = TRPLoginHelper()
    
    private let guestFirstName: String = "Guest"
    private let guestLastName: String = "User"
    private let tripianFirstName: String = "Tripian"
    private let tripianLastName: String = "User"
    private lazy var guestEmail: String = {
        "\(getUUID())@tripianguest.com"
    }()
    private let guestPsw = "Tripian1234"
    private let loginSequence = NexusLoginSequence()
    
    func login() {
        
    }
    
    func guestLogin(completion: @escaping ((Bool) -> Void)) {
        _ = loginSequence.begin()
        NexusTokenOwnerStore.clear()
        TRPRestKit().guestLogin(firstName: guestFirstName, lastName: guestLastName, email: guestEmail, password: guestPsw) { (_, error) in
            if let error = error as? TRPErrors {
                EvrAlertView.showAlert(contentText: error.localizedDescription, type: .error)
                completion(false)
                return
            }
            completion(true)
        }
    }

    /// Light-logs in `uniqueId` and records it as the stored token's owner when this login is still the latest and
    /// the stored token is the one it returned (`NexusTokenOwnerStore.ownerUpdate`).
    /// - Parameter showsErrorAlert: false for a background refresh whose failure the user must not see.
    func lightLogin(uniqueId: String,
                    firstName: String? = nil,
                    lastName: String? = nil,
                    showsErrorAlert: Bool = true,
                    completion: @escaping ((Bool) -> Void)) {
        let login = loginSequence.begin()
        if NexusTokenOwnerStore.owner != uniqueId {
            NexusTokenOwnerStore.clear()
        }
        TRPRestKit().lightLogin(uniqueId: uniqueId, firstName: firstName, lastName: lastName) { [loginSequence] (result, error) in
            NexusTokenOwnerStore.apply(NexusTokenOwnerStore.ownerUpdate(
                afterLightLoginOf: uniqueId,
                isLatestLogin: loginSequence.isLatest(login),
                succeeded: error == nil,
                responseToken: (result as? TRPLoginInfoModel)?.idToken,
                storedToken: TRPUserPersistent.tokenInfo?.idToken))
            if let error = error as? TRPErrors {
                if showsErrorAlert {
                    EvrAlertView.showAlert(contentText: error.localizedDescription, type: .error)
                }
                completion(false)
                return
            }
            completion(true)
        }
    }
    
    func login(email: String,
               password: String? = nil,
               completion: @escaping ((Bool) -> Void)) {
        var psw = guestPsw
        if let password {
            psw = password
        }
        _ = loginSequence.begin()
        NexusTokenOwnerStore.clear()
        TRPRestKit().login(withEmail: email, password: psw) { [weak self] (result, error) in
            if error is TRPErrors {
                self?.register(email: email, completion: completion)
                return
            }
            completion(true)
        }
    }
    
    private func register(email: String,
                          password: String? = nil,
                          name: String? = nil,
                          lastName: String? = nil,
                          completion: @escaping ((Bool) -> Void)) {
        var psw = guestPsw
        var firstName = ""
        var surname = ""
        if let password {
            psw = password
        }
        if let name {
            firstName = name
        }
        if let lastName {
            surname = lastName
        }
        _ = loginSequence.begin()
        NexusTokenOwnerStore.clear()
        TRPRestKit().register(email: email, password: psw, firstName: firstName, lastName: surname) { (result, error) in
            if let error = error as? TRPErrors {
                EvrAlertView.showAlert(contentText: error.localizedDescription, type: .error)
                completion(false)
            }
            completion(true)
        }
    }
    
    private func getUUID() -> String {
        var uuid = ""
        if let uuidString = UIDevice.current.identifierForVendor?.uuidString {
            uuid = uuidString
        } else {
            uuid = UUID().uuidString
        }
        return uuid
    }
}
