//
//  SplasViewController.swift
//  TRPCoreKit
//
//  Created by Cem Çaygöz on 13.08.2025.
//

import UIKit

/// How the splash's login finished: before the flow could continue, or in the background of a reused session.
enum SplashLoginMode: Equatable {
    case blocking
    case background(succeeded: Bool)
}

protocol SplashViewControllerDelegate: AnyObject {
    func datasFetchCompleted()
    func datasFetchFailed()
    func splashLoginFinished(_ mode: SplashLoginMode)
}

extension SplashViewControllerDelegate {
    func splashLoginFinished(_ mode: SplashLoginMode) {}
}

class SplashViewController: TRPBaseUIViewController {
    
    var delegate: SplashViewControllerDelegate?
    var uniqueId: String? = nil
    var email: String? = nil
    var password: String? = nil
    /// When true the stored session already belongs to `uniqueId`: the flow continues at once and the
    /// light login only refreshes it in the background, without an error alert.
    var reusesSession = false

    private var loginSuccess: Bool = false
    private var languagesFetched: Bool = false
    /// True once the splash passed the open to the next screen; from then on the window loader belongs to that screen.
    private(set) var hasHandedOffOpen = false
    /// Number of opening loader shows the splash requested.
    private(set) var openingLoaderShowRequests = 0

    override func viewDidLoad() {
        super.viewDidLoad()
        hideNavigationBar()
        // Do any additional setup after loading the view.
        self.view.backgroundColor = .white
        fetchLanguages()
        TRPFonts.registerAll()
//        TRPFonts.debugRegisterAndReport()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        showLottieLoader()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        NexusPerfTrace.mark("splash appeared")
        showLottieLoader()
    }

    private func showLottieLoader() {
        guard !hasHandedOffOpen else {
            NexusPerfTrace.mark("splash loader show suppressed")
            return
        }
        openingLoaderShowRequests += 1
        // Splash → first GetTimeline are part of the same "opening the app" moment,
        // so use the same localized message as the timeline initial fetch — the
        // window-attached loader carries through without a flicker between them.
        let message = LoadingLocalizationKeys.localized(LoadingLocalizationKeys.gettingYourItineraryPlan)
        viewModel(showLottie: .fullScreen, textMode: .single(message))
    }

    private func hideLottieLoader() {
        viewModel(hideLottie: .fullScreen)
    }

    func start() {
        if let uniqueId {
            startForLightLogin()
            return
        }
        if let email {
            if let password {
                startWithEmailAndPassword(email, password)
                return
            }
            startWithEmail(email)
            return
        }
        startForGuest()
    }

    private func startForLightLogin() {
        if reusesSession {
            startWithReusedSession()
            return
        }
        TRPLoginHelper.shared.lightLogin(uniqueId: uniqueId!) { [weak self] (result) in
            if result {
                TRPAnalytics.log(TRPAnalyticsEvent.loginSuccess)
                NexusPerfTrace.mark("login done (blocking)")
                self?.delegate?.splashLoginFinished(.blocking)
                self?.loginSuccess = true
                self?.checkAllDatasFetched()
            } else {
                TRPAnalytics.log(TRPAnalyticsEvent.error, [
                    TRPAnalyticsParam.screenName: TRPAnalyticsScreen.splash,
                    TRPAnalyticsParam.errorCode: "light_login_failed"
                ])
                self?.hideLottieLoader()
                self?.delegate?.datasFetchFailed()
            }
        }
    }

    /// Continues on the stored session and refreshes the light login in the background; the delegate hears
    /// the outcome even after the splash is gone.
    private func startWithReusedSession() {
        let delegate = self.delegate
        loginSuccess = true
        NexusPerfTrace.mark("login done (reused)")
        TRPLoginHelper.shared.lightLogin(uniqueId: uniqueId!, showsErrorAlert: false) { result in
            if result {
                TRPAnalytics.log(TRPAnalyticsEvent.loginSuccess)
            }
            NexusPerfTrace.mark("login done (background)")
            delegate?.splashLoginFinished(.background(succeeded: result))
        }
        checkAllDatasFetched()
    }

    private func startForGuest() {
        TRPLoginHelper.shared.guestLogin { [weak self] (result) in
            if result {
                self?.loginSuccess = true
                self?.checkAllDatasFetched()
            } else {
                self?.hideLottieLoader()
                self?.delegate?.datasFetchFailed()
            }
        }
    }

    public func startWithEmail(_ email: String) {
        TRPLoginHelper.shared.login(email: email) { [weak self] (result) in
            if result {
                self?.loginSuccess = true
                self?.checkAllDatasFetched()
            } else {
                self?.hideLottieLoader()
                self?.delegate?.datasFetchFailed()
            }
        }
    }

    public func startWithEmailAndPassword(_ email: String, _ password: String) {
        TRPLoginHelper.shared.login(email: email, password: password) { [weak self] (result) in
            if result {
                self?.loginSuccess = true
                self?.checkAllDatasFetched()
            } else {
                self?.hideLottieLoader()
                self?.delegate?.datasFetchFailed()
            }
        }
    }
    
    private func fetchLanguages() {
        TRPLanguagesController.shared.getLanguages() { [weak self] result in
            NexusPerfTrace.mark("languages ready")
            self?.languagesFetched = true
            self?.checkAllDatasFetched()
        }
    }
    
    private func checkAllDatasFetched() {
        guard loginSuccess, languagesFetched else { return }

        // Fetch cities in background after login success (non-blocking)
        TRPCityCache.shared.fetchCitiesIfNeeded()

        // Don't hide here — the Lottie loader is window-attached, so the next VC's
        // `showOnWindow(...)` simply refreshes the text mode without a flicker.
        handOffOpen()
    }

    /// Passes the open to the delegate and leaves the stack; a later appearance callback of the splash no longer shows the loader.
    func handOffOpen() {
        hasHandedOffOpen = true
        delegate?.datasFetchCompleted()
        navigationController?.popViewController(animated: false)
    }

}
