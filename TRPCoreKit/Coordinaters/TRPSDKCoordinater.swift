//
//  TRPCoordinater.swift
//  TRPCoreKit
//
//  Created by Evren Yaşar on 6.11.2018.
//  Copyright © 2018 Tripian Inc. All rights reserved.
//

import Foundation
import UIKit
import TRPFoundationKit
import TRPRestKit

public protocol TRPSDKCoordinaterDelegate: AnyObject {
    func trpSdkCoordinaterMyTripsButtonPressed(_ coordinate: TRPSDKCoordinater, item: TRPBarButtonItem, navigationController: UINavigationController, vc: UIViewController)
    func trpSdkCoordinaterUserSignOut(_ coordinater: TRPSDKCoordinater)
    func trpSdkCoordinaterUserDelete(_ coordinater: TRPSDKCoordinater)
}
let Log = TRPLogger(prefixText: "Tripian/TRPCoreKit")
public class TRPSDKCoordinater {
    
    public weak var delegate: TRPSDKCoordinaterDelegate?
    private var navigationController: UINavigationController
    private var tripCreateCoordinater: TRPCreateTripCoordinater?
    private var userProfileCoordinater: TRPUserProfileCoordinater?
    private var tripModeCoordinater: TRPTripModeCoordinater?

    private var canBackFromMyTrip = true

    // Timeline-related properties
    private var timelineModelRepository: TRPTimelineModelRepository?
    private var timelineRepository: TRPTimelineRepository?

    // Store itinerary data for opening after splash completes
    private var pendingItineraryModel: TRPItineraryWithActivities?
    private var pendingTripHash: String?

    // Nexus flow: kept so back from a freshly-created timeline can land on My Plans.
    private var nexusMyPlansVC: NexusMyPlansVC?
    // Nexus flow: set before the splash so datasFetchCompleted() routes Nexus data
    // processing instead of the default My-Trips opening. Login is the splash's
    // light-login; the plugin performs no login/register itself.
    private var nexusFlow = false
    private var pendingNexusReservations: String?
    private var nexusUniqueId: String?
    private var nexusEntryPreload: NexusEntryPreload?
    
    private var alertMessage: (title: String?, message: String)? {
        didSet {
            guard let message = alertMessage else {return}
            myTrip.alertMessage = message
        }
    }
    
    
    //--------- USE CASES
    lazy var userTripUseCases: TRPUserTripUseCases = {
        return TRPUserTripUseCases()
    }()
    
    lazy var cityUseCases: TRPCityUseCases = {
        return TRPCityUseCases()
    }()
    
    lazy var languagesUseCases: TRPLanguagesUseCases = {
        return TRPLanguagesUseCases()
    }()
    
    private lazy var questionUseCases: TRPQuestionsUseCases = {
       return TRPQuestionsUseCases()
    }()
    
    private lazy var userInfoUseCases: TRPUserInfoUseCases = {
        return TRPUserInfoUseCases()
    }()
    
    private lazy var companionUseCases: TRPCompanionUseCases = {
        return TRPCompanionUseCases()
    }()
    
    // Timeline use cases
    private lazy var createTimelineUseCase: TRPCreateTimelineUseCase = {
        let repo = timelineRepository ?? TRPTimelineRepository()
        timelineRepository = repo
        return TRPCreateTimelineUseCase(repository: repo)
    }()
    
    private lazy var fetchTimelineCheckAllPlanUseCase: TRPTimelineCheckAllPlanUseCases = {
        let timelineRepo = timelineRepository ?? TRPTimelineRepository()
        let timelineModelRepo = timelineModelRepository ?? TRPTimelineModelRepository()
        timelineRepository = timelineRepo
        timelineModelRepository = timelineModelRepo
        return TRPTimelineCheckAllPlanUseCases(timelineRepository: timelineRepo, timelineModelRepository: timelineModelRepo)
    }()
    
    private lazy var myTrip: MyTripVC = {
        return makeMyTrip()
    }()
    
    private static let translationsWaitTimeout: TimeInterval = 30

    public init(navigationController: UINavigationController, canBack: Bool = true) {
        self.navigationController = navigationController
        self.canBackFromMyTrip = canBack
        TRPFonts.registerAll()
    }
    
     private func setupSomeGeneralAppearances() {
        UIView.appearance(whenContainedInInstancesOf: [UIAlertController.self]).tintColor = TRPColor.darkGrey
        navigationController.navigationBar.setNexusBar()
    }
    
    /// Starts the splash. When the navigation controller is still empty (not yet presented), the splash becomes
    /// its root synchronously so the first presented frame already shows it.
    private func startWithSplashVC(uniqueId: String? = nil, email: String? = nil, password: String? = nil,
                                   reusesSession: Bool = false) {
        // Fetch cities for coordinate-based city lookup (async, no auth required)
        TRPCityCache.shared.fetchCitiesIfNeeded()

        // Prefetch POI categories for filtering (async, no auth required)
        TRPPoiUseCases.prefetchCategories()

        let vc = SplashViewController()
        vc.delegate = self
        vc.uniqueId = uniqueId
        vc.email = email
        vc.password = password
        vc.reusesSession = reusesSession
        vc.start()
        guard !navigationController.viewControllers.isEmpty else {
            navigationController.view.backgroundColor = .white
            navigationController.setViewControllers([vc], animated: false)
            setupSomeGeneralAppearances()
            return
        }
        DispatchQueue.main.async {
            self.navigationController.pushViewController(vc, animated: true)
            self.setupSomeGeneralAppearances()
        }
    }
    
    public func startForGuest(uniqueId: String? = nil) {
        startWithSplashVC(uniqueId: uniqueId)
    }

    public func startWithEmail(_ email: String) {
        startWithSplashVC(email: email)
    }

    public func startWithEmailAndPassword(_ email: String, _ password: String) {
        startWithSplashVC(email: email, password: password)
    }
    
    /// Start with TRPItineraryWithActivities model to create a timeline
    /// Opens splash screen first to handle translations and login, then opens timeline itinerary screen
    /// - Parameters:
    ///   - itineraryModel: TRPItineraryWithActivities model containing timeline data
    ///   - tripHash: Optional trip hash. If provided, fetches existing timeline instead of creating new one
    ///   - uniqueId: Optional unique identifier. If not provided, uses device's identifierForVendor
    public func startWithItinerary(_ itineraryModel: TRPItineraryWithActivities, tripHash: String? = nil, uniqueId: String? = nil) {
        checkAllApiKey()
        // Note: get-user is not fetched anywhere — there is no profile screen in this SDK.
        // Fetch cities for coordinate-based city lookup (async, no auth required)
        TRPCityCache.shared.fetchCitiesIfNeeded()

        // Store itinerary data to be used after splash completes
        pendingItineraryModel = itineraryModel
        pendingTripHash = tripHash

        // Determine uniqueId: use provided value, fall back to itinerary's uniqueId, then device ID
        let effectiveUniqueId: String
        if let providedId = uniqueId, !providedId.isEmpty {
            effectiveUniqueId = providedId
        } else if !itineraryModel.uniqueId.isEmpty {
            effectiveUniqueId = itineraryModel.uniqueId
        } else {
            effectiveUniqueId = UIDevice.current.identifierForVendor?.uuidString ?? UUID().uuidString
        }

        // Start with splash screen to handle translations and login
        startWithSplashVC(uniqueId: effectiveUniqueId)
    }

    public func start() {
        checkAllApiKey()
        // Note: get-user is not fetched anywhere — there is no profile screen in this SDK.
        // Fetch cities for coordinate-based city lookup (async, no auth required)
        TRPCityCache.shared.fetchCitiesIfNeeded()
        // Prefetch POI categories for filtering (async, no auth required)
        TRPPoiUseCases.prefetchCategories()
        runWhenTranslationsReady {
            self.startFirstVC()
        }
    }

    /// Runs `action` once on the main queue when the current language's translations are available.
    /// Entry points that bypass the splash use this; a cached translation set opens immediately
    /// and is refreshed in the background, otherwise the fetch is awaited behind the window loader
    /// for at most `translationsWaitTimeout`, after which the screen opens with fallback strings.
    private func runWhenTranslationsReady(_ action: @escaping () -> Void) {
        let languages = TRPLanguagesController.shared
        guard !languages.applyCachedCurrentLanguage() else {
            languages.getLanguages()
            DispatchQueue.main.async(execute: action)
            return
        }
        var pendingAction: (() -> Void)? = action
        var timeout: DispatchWorkItem?
        let finish = {
            guard let action = pendingAction else { return }
            pendingAction = nil
            timeout?.cancel()
            timeout = nil
            TRPLottieLoadingVC.shared.hideFromWindow(completion: action)
        }
        let timeoutItem = DispatchWorkItem(block: finish)
        timeout = timeoutItem
        DispatchQueue.main.async {
            guard pendingAction != nil else { return }
            TRPLottieLoadingVC.shared.showOnWindow(textMode: .none)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.translationsWaitTimeout, execute: timeoutItem)
        languages.getLanguages { _ in
            finish()
        }
    }
    
    private func startFirstVC() {

        let vc = myTrip
//        myTrip.isNexus = isAppForNexus
        //navigationController.pushViewController(vc, animated: true)
        DispatchQueue.main.async {
            self.navigationController.pushViewController(vc, animated: true)
            self.setupSomeGeneralAppearances()
            // Show onboarding after VC is visible
            self.showOnboardingIfNeeded(from: vc)
        }
    }
    
    public func startForNexus(bookingDetailUrl: String, startDate: String?, endDate: String?, meetingPoint: String?, numberOfAdults: Int?, numberOfChildren: Int?, bookingReferenceId: String? = nil, reservations: String? = nil) {
        checkAllApiKey()
        // Note: get-user is not fetched anywhere — there is no profile screen in this SDK.
        // Fetch cities for coordinate-based city lookup (async, no auth required)
        TRPCityCache.shared.fetchCitiesIfNeeded()
        runWhenTranslationsReady {
            let vc = self.myTrip
            vc.bookingDetailUrl = bookingDetailUrl
            self.navigationController.pushViewController(vc, animated: true)
            self.setupSomeGeneralAppearances()
            self.showOnboardingIfNeeded(from: vc)
        }
        //navigationController.pushViewController(makePaymetnViewController(), animated: true)
        //navigationController.pushViewController(makeBilling(), animated: true)
    }
    
//     func makeBilling() -> UIViewController {
//        let viewModel = ExperienceBillingViewModel()
//        viewModel.billingUseCases = bookingUseCases
//        viewModel.paymentUseCases = bookingUseCases
//        
//        let viewController = ExperienceBillingViewController(viewModel: viewModel)
//        viewModel.delegate = viewController
//        
//        viewModel.start()
//        return viewController
//    }
    
    public func addAlertMessage(title: String?, message: String) {
        alertMessage = (title: title, message: message)
    }
    
    internal var isLoaderOnView = false
    
    
    private var laoderVC: TRPLoaderVC = TRPLoaderVC()
    
     public func showTripianLoader(_ show: Bool) {
        if show {
            if !self.isLoaderOnView {
                self.laoderVC.modalPresentationStyle = .overCurrentContext
                self.navigationController.present(self.laoderVC, animated: false, completion: nil)
                self.laoderVC.show()
            }
        } else {
            self.laoderVC.dismiss(animated: false, completion: nil)
        }
        self.isLoaderOnView.toggle()
    }
    
//    public func getLanguages() {
//        showTripianLoader(true)
//        TRPLanguagesController.shared.getLanguages() { result in
//            self.showTripianLoader(false)
//        }
//    }
    
//     private func makePaymentViewController() -> UIViewController {
//        let viewModel = PaymentViewModel()
//        viewModel.paymentUseCases = bookingUseCases
//        let viewController = PaymentViewController(viewModel: viewModel)
//        viewModel.delegate = viewController
//        return viewController
//    }
    
     public func remove() {
        TRPAnalytics.log(TRPAnalyticsEvent.sdkClosed)
        self.navigationController.dismiss(animated: true)
    }

    /// Resets the onboarding state, allowing it to be shown again
    /// Call this method if you want to show the onboarding to the user again
    public static func resetOnboarding() {
        TRPOnboardingStorage.reset()
    }

}

extension TRPSDKCoordinater: SplashViewControllerDelegate {
    func datasFetchCompleted() {
        // Nexus flow: run Nexus data processing (reservations → route) instead of
        // the default My-Trips opening. Onboarding is intentionally skipped for Nexus.
        if nexusFlow {
            nexusFlow = false
            routeNexusEntry()
            return
        }

        // Note: get-user (userProfile) is intentionally not fetched — there is no
        // profile screen in this SDK, so the user info is not needed on any flow.

        // Show onboarding first (if needed), then proceed with flow
        showOnboardingThenProceed { [weak self] in
            guard let self = self else { return }

            // Check if we have pending itinerary model to open
            if let itineraryModel = self.pendingItineraryModel {
                // Clear pending data first
                let tripHash = self.pendingTripHash
                self.pendingItineraryModel = nil
                self.pendingTripHash = nil

                // Always open TimelineVC immediately - it will show loading
                // ViewModel handles city resolution and either creates timeline or shows no-city state
                let viewModel = TRPTimelineItineraryViewModel(itineraryModel: itineraryModel, tripHash: tripHash)
                let viewController = TRPTimelineItineraryVC(viewModel: viewModel)
                viewController.delegate = self

                // Replace splash with timeline VC
                self.navigationController.setViewControllers([viewController], animated: true)
            } else {
                // Normal flow: open MyTrips screen
                self.startFirstVC()
            }
        }
    }

    func splashLoginFinished(_ mode: SplashLoginMode) {
        switch mode {
        case .blocking:
            nexusEntryPreload?.authorizedRequestsAllowed()
        case .background(let succeeded):
            nexusEntryPreload?.backgroundLoginFinished(succeeded: succeeded)
        }
    }

    func datasFetchFailed() {
        nexusEntryPreload = nil
        TRPAnalytics.log(TRPAnalyticsEvent.sdkClosed)
        navigationController.dismiss(animated: true)

        // Clear pending data on failure
        pendingItineraryModel = nil
        pendingTripHash = nil
    }

}

// MARK: - Nexus create-trip flow
// Built from scratch; does NOT use MyTripVC / TRPCreateTripCoordinater. The host
// (TripianPlugin) has already logged in + fetched languages before calling this,
// so we route directly without re-entering the splash login (which would re-auth
// by uniqueId and could switch away from the host's session). This reuses the
// same create path that startWithItinerary funnels into post-splash.
extension TRPSDKCoordinater {

    /// Single Nexus entry. With reservations → parse → create a timeline. Without
    /// reservations → show the user's not-past timelines (My Plans), or the
    /// create-from-scratch flow when there are none.
    public func startForNexusFlow(reservations: String?, uniqueId: String?) {
        // The plugin only forwards data. The SDK splash does the light-login
        // (uniqueId) + languages, exactly like startWithItinerary; afterwards
        // datasFetchCompleted() calls routeNexusEntry(). No register/plain login.
        pendingNexusReservations = reservations
        nexusUniqueId = uniqueId
        nexusFlow = true
        NexusTripStore.isNexusFlow = true
        NexusTripStore.activeUniqueId = uniqueId
        // Nexus uses the Juniper provider (id 7, "J_" activity-id prefix); all
        // provider-dependent code reads TRPCoreKit.shared.provider.
        TRPCoreKit.shared.provider = .nexus
        NexusPerfTrace.start()
        let reusesSession = NexusSessionReusePolicy.decide(tokenOwner: NexusTokenOwnerStore.owner,
                                                           uniqueId: uniqueId,
                                                           tokenValid: TRPUserPersistent.isTokenValid,
                                                           hasToken: TRPUserPersistent.tokenInfo != nil) == .reuse
        nexusEntryPreload = NexusEntryPreload.live(reservationsJson: reservations,
                                                   storedTripHash: NexusTripStore.tripHash(for: uniqueId),
                                                   reusesSession: reusesSession)
        startWithSplashVC(uniqueId: uniqueId, reusesSession: reusesSession)
    }

    /// Nexus-specific data processing, run after the splash's light-login. Parses
    /// the host-sent reservations, then:
    ///  - no reservations → My Plans / create-from-scratch;
    ///  - only city-pending reservations + a stored timeline → open it fetch-only (no sync this open) when it
    ///    can be fetched, otherwise as if there were no reservations;
    ///  - reservations + a stored timeline whose date range overlaps the itinerary's
    ///    → RESUME it (the fetch+reconcile path syncs: adds new, drops
    ///    out-of-range/removed-city);
    ///  - stored timeline whose dates do not overlap → clear the stored hash, CREATE new;
    ///  - no stored timeline or unreachable → CREATE new.
    private func routeNexusEntry() {
        let reservations = pendingNexusReservations
        let uniqueId = nexusUniqueId
        pendingNexusReservations = nil
        let preload = nexusEntryPreload ?? NexusEntryPreload.live(reservationsJson: reservations,
                                                                  storedTripHash: NexusTripStore.tripHash(for: uniqueId),
                                                                  reusesSession: false)
        preload.authorizedRequestsAllowed()
        preload.whenOutcomeReady { [weak self] outcome in
            guard let self = self else { return }
            if case .pendingOnly(let pendingCount) = outcome, let storedHash = NexusTripStore.tripHash(for: uniqueId) {
                Self.storedPlanIsReachable(tripHash: storedHash,
                                           fetchTimeline: Self.storedTimelineFetch(preload, storedHash: storedHash)) { [weak self] reachable in
                    guard let self = self else { return }
                    self.finishNexusEntry(preload)
                    if reachable {
                        NexusPerfTrace.mark("entry decision (resume)")
                        self.logSdkOpened(entry: "resume", reservationCount: pendingCount, tripHash: storedHash)
                        self.showNexusTimeline(viewModel: Self.existingTripViewModel(tripHash: storedHash,
                                                                                     prefetchedTimeline: Self.prefetched(preload, storedHash: storedHash)),
                                               keepMyPlansRoot: false)
                    } else {
                        NexusPerfTrace.mark("entry decision (myplans)")
                        self.logSdkOpened(entry: "empty", reservationCount: 0)
                        self.routeNexusEmptyEntry()
                    }
                }
                return
            }
            guard let itinerary = outcome.itinerary,
                  !(itinerary.destinationItems.isEmpty && (itinerary.tripItems ?? []).isEmpty) else {
                self.finishNexusEntry(preload)
                NexusPerfTrace.mark("entry decision (myplans)")
                self.logSdkOpened(entry: "empty", reservationCount: 0)
                self.routeNexusEmptyEntry()
                return
            }
            let reservationCount = itinerary.tripItems?.count ?? 0
            guard let storedHash = NexusTripStore.tripHash(for: uniqueId) else {
                self.finishNexusEntry(preload)
                NexusPerfTrace.mark("entry decision (create)")
                self.logSdkOpened(entry: "create", reservationCount: reservationCount)
                self.openNexusTimeline(itinerary: itinerary, tripHash: nil, keepMyPlansRoot: false)
                return
            }
            Self.storedTimelineFetch(preload, storedHash: storedHash)(storedHash) { [weak self] result in
                guard let self = self else { return }
                DispatchQueue.main.async {
                    self.finishNexusEntry(preload)
                    let decision = NexusResumePolicy.decide(fetchResult: result,
                                                            itinerary: itinerary,
                                                            backgroundLoginFailed: preload.backgroundLoginFailed)
                    if decision == .resume || decision == .recreate {
                        print("[NexusSDK] resume gate: dates overlap=\(decision == .resume)")
                    }
                    switch decision {
                    case .resume:
                        NexusPerfTrace.mark("entry decision (resume)")
                        self.logSdkOpened(entry: "resume", reservationCount: reservationCount, tripHash: storedHash)
                        self.openNexusTimeline(itinerary: itinerary, tripHash: storedHash, keepMyPlansRoot: false,
                                               prefetchedTimeline: try? result.get())
                    case .recreate:
                        NexusPerfTrace.mark("entry decision (recreate)")
                        NexusTripStore.clear(for: uniqueId)
                        self.logSdkOpened(entry: "create", reservationCount: reservationCount)
                        self.openNexusTimeline(itinerary: itinerary, tripHash: nil, keepMyPlansRoot: false)
                    case .create:
                        NexusPerfTrace.mark("entry decision (create)")
                        self.logSdkOpened(entry: "create", reservationCount: reservationCount)
                        self.openNexusTimeline(itinerary: itinerary, tripHash: nil, keepMyPlansRoot: false)
                    case .loginFailed:
                        NexusPerfTrace.mark("entry decision (login failed)")
                        self.endNexusEntryAfterLoginFailure()
                    }
                }
            }
        }
    }

    /// Fetch of the stored timeline that reuses the preload's gate result when it was started for `storedHash`.
    static func storedTimelineFetch(_ preload: NexusEntryPreload,
                                    storedHash: String) -> (String, @escaping (Result<TRPTimeline, Error>) -> Void) -> Void {
        guard preload.storedTripHash == storedHash else {
            return { hash, completion in
                TRPTimelineRepository().fetchTimeline(tripHash: hash, completion: completion)
            }
        }
        return { _, completion in preload.fetchStoredTimeline(completion) }
    }

    /// The preload's stored timeline when it belongs to `storedHash`.
    static func prefetched(_ preload: NexusEntryPreload, storedHash: String) -> TRPTimeline? {
        guard preload.storedTripHash == storedHash else { return nil }
        return preload.storedTimeline
    }

    /// Ends the open the way a failed splash login does: logs the login error, hides the loader and closes the SDK.
    private func endNexusEntryAfterLoginFailure() {
        TRPAnalytics.log(TRPAnalyticsEvent.error, [
            TRPAnalyticsParam.screenName: TRPAnalyticsScreen.splash,
            TRPAnalyticsParam.errorCode: "light_login_failed"
        ])
        TRPLottieLoadingVC.shared.hideFromWindow(completion: nil)
        datasFetchFailed()
    }

    private func finishNexusEntry(_ preload: NexusEntryPreload) {
        if nexusEntryPreload === preload {
            nexusEntryPreload = nil
        }
    }

    private func logSdkOpened(entry: String, reservationCount: Int, tripHash: String? = nil) {
        TRPAnalytics.log(TRPAnalyticsEvent.sdkOpened, [
            TRPAnalyticsParam.entry: entry,
            TRPAnalyticsParam.reservationCount: reservationCount,
            TRPAnalyticsParam.tripHash: tripHash
        ])
    }

    private func routeNexusEmptyEntry() {
        let useCase = TRPUserTimelineUseCases()
        useCase.executeUpcomingTimeline { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                let trips = (try? result.get()) ?? []
                print("[NexusSDK] routeNexusEmptyEntry upcoming trips=\(trips.count)")
                if trips.isEmpty {
                    self.presentNexusCitySelection(asRoot: true)
                } else {
                    self.presentNexusMyPlans(initialTrips: trips)
                }
            }
        }
    }

    private func presentNexusMyPlans(initialTrips: [TRPTimeline]) {
        let vc = NexusMyPlansVC()
        vc.initialTrips = initialTrips
        nexusMyPlansVC = vc
        vc.onClose = { [weak self] in self?.remove() }
        vc.onAddTrip = { [weak self] in self?.presentNexusCitySelection(asRoot: false) }
        vc.onSelectTrip = { [weak self] trip in
            TRPAnalytics.log(TRPAnalyticsEvent.tripSelected, [
                TRPAnalyticsParam.tripHash: trip.tripHash,
                TRPAnalyticsParam.cityId: trip.city.id,
                TRPAnalyticsParam.cityName: trip.city.name
            ])
            self?.openNexusTimeline(forExisting: trip)
        }
        navigationController.setViewControllers([vc], animated: true)
    }

    private func presentNexusCitySelection(asRoot: Bool) {
        // City selection manages its own loader (only when the city cache is cold),
        // so drop the entry overlay here to avoid a stuck loader on the warm path.
        TRPLottieLoadingVC.shared.hideFromWindow(completion: nil)
        let vc = NexusCitySelectionVC()
        vc.onBack = { [weak self] in
            guard let self = self else { return }
            if asRoot { self.remove() } else { self.navigationController.popViewController(animated: true) }
        }
        vc.onNext = { [weak self] city in
            TRPAnalytics.log(TRPAnalyticsEvent.citySelected, [
                TRPAnalyticsParam.cityId: city.id,
                TRPAnalyticsParam.cityName: city.name
            ])
            self?.presentNexusDateSelection(city: city)
        }
        if asRoot {
            navigationController.setViewControllers([vc], animated: true)
        } else {
            navigationController.pushViewController(vc, animated: true)
        }
    }

    private func presentNexusDateSelection(city: TRPCity) {
        let vc = NexusDateSelectionVC()
        vc.city = city
        vc.onBack = { [weak self] in self?.navigationController.popViewController(animated: true) }
        vc.onComplete = { [weak self] itinerary in
            TRPAnalytics.log(TRPAnalyticsEvent.datesSelected, [
                TRPAnalyticsParam.cityId: city.id,
                TRPAnalyticsParam.cityName: city.name,
                TRPAnalyticsParam.startDate: itinerary.startDatetime,
                TRPAnalyticsParam.endDate: itinerary.endDatetime
            ])
            self?.openNexusTimeline(itinerary: itinerary, tripHash: nil, keepMyPlansRoot: true)
        }
        navigationController.pushViewController(vc, animated: true)
    }

    private func openNexusTimeline(itinerary: TRPItineraryWithActivities, tripHash: String?, keepMyPlansRoot: Bool,
                                   prefetchedTimeline: TRPTimeline? = nil) {
        let viewModel = TRPTimelineItineraryViewModel(itineraryModel: itinerary, tripHash: tripHash,
                                                      prefetchedTimeline: prefetchedTimeline)
        showNexusTimeline(viewModel: viewModel, keepMyPlansRoot: keepMyPlansRoot)
    }

    /// Opens an existing timeline (My Plans tap) without host reservations, so it is only fetched and never synced.
    private func openNexusTimeline(forExisting trip: TRPTimeline) {
        showNexusTimeline(viewModel: Self.existingTripViewModel(tripHash: trip.tripHash), keepMyPlansRoot: true)
    }

    /// Fetches the stored timeline of a pending-only open and reports once, on the main queue, whether it can be
    /// shown; no answer within `timeout` counts as unreachable. A failed fetch neither clears the stored hash nor
    /// touches any segment.
    static func storedPlanIsReachable(
        tripHash: String,
        timeout: TimeInterval = 15,
        fetchTimeline: @escaping (String, @escaping (Result<TRPTimeline, Error>) -> Void) -> Void = { hash, completion in
            TRPTimelineRepository().fetchTimeline(tripHash: hash, completion: completion)
        },
        completion: @escaping (Bool) -> Void
    ) {
        let finish = SingleCompletion<Bool> { reachable in
            DispatchQueue.main.async { completion(reachable) }
        }
        finish.expire(after: timeout, with: false)
        fetchTimeline(tripHash) { result in
            finish((try? result.get()) != nil)
        }
    }

    /// Fetch-only view model for an existing trip: no itinerary, so no reconcile, booked-time sync or date-range edit runs.
    /// A `prefetchedTimeline` is shown without fetching it again.
    static func existingTripViewModel(tripHash: String, prefetchedTimeline: TRPTimeline? = nil) -> TRPTimelineItineraryViewModel {
        return TRPTimelineItineraryViewModel(tripHash: tripHash, prefetchedTimeline: prefetchedTimeline)
    }

    private func showNexusTimeline(viewModel: TRPTimelineItineraryViewModel, keepMyPlansRoot: Bool) {
        let vc = TRPTimelineItineraryVC(viewModel: viewModel)
        vc.delegate = self
        if keepMyPlansRoot, let myPlans = nexusMyPlansVC {
            navigationController.setViewControllers([myPlans, vc], animated: true)
        } else {
            navigationController.setViewControllers([vc], animated: true)
        }
    }
}

//extension TRPSDKCoordinater: ExperienceDetailViewControllerDelegate, ExperienceAvailabilityViewControllerDelegate {
//    
//    func experienceAvailabilityOpenBilling(_ navigationController: UINavigationController?,
//                                           viewController: UIViewController) {
//        
//    }
//    
//    func experienceAvailabilityOpenBooking(_ navigationController: UINavigationController?,
//                                           viewController: UIViewController,
//                                           bookingParameters: [GYGBookingParameter],
//                                           language: GYGCondLanguage?,
//                                           pickUp: String?) {
//        let viewModel = ExperienceRequirementFieldViewModel(bookingParameters: bookingParameters, language: language,pickUp: pickUp)
//        viewModel.postBookingUseCase = bookingUseCases
//        viewModel.bookingParametersUseCase = bookingUseCases
//        let viewController = ExperienceRequirementFieldViewController(viewModel: viewModel)
//        viewModel.delegate = viewController
//        viewController.delegate = self
//        viewModel.start()
//        navigationController?.pushViewController(viewController, animated: true)
//    }
//    
//    public func experienceDetailVCOpenReviews(_ navigationController: UINavigationController?, viewController: UIViewController, tourId: Int) {
//        
//    }
//    
//    public func experienceDetailVCOpenAvailability(_ navigationController: UINavigationController?, viewController: UIViewController, tourId: Int) {
//        let viewModel = ExperienceAvailabilityViewModel(tourId: tourId)
//        viewModel.bookingOptionUseCase = bookingUseCases
//        let viewController = ExperienceAvailabilityViewController(viewModel: viewModel)
//        viewModel.delegate = viewController
//        viewController.delegate = self
//        navigationController?.pushViewController(viewController, animated: true)
//    }
//    
//    public func experienceDetailVCOpenMoreInfo(_ navigationController: UINavigationController?, viewController: UIViewController, tour: GYGTour) {
//        let viewModel = ExperienceMoreInfoViewModel(tour: tour)
//        let viewController = ExperienceMoreInfoViewController(viewModel: viewModel)
//        viewModel.delegate = viewController
//        viewModel.start()
//        navigationController?.pushViewController(viewController, animated: true)
//    }
//    
//    
//    private func testViewController() -> UIViewController{
//        // 61038 Tek istanbul turu
//        // 49897 Birden fazla opsiyonlu tur
//        // 203728 Dil ve gerekli bilgi isteği ----
//        // 18863 group tur lu
//        // 55777
//        // çok saatli 192699
//        let viewModel = ExperienceDetailViewModel(tourId: 192699, isFromTripDetail: true)
//        let viewController = ExperienceDetailViewController(viewModel: viewModel)
//        viewModel.delegate = viewController
//        viewController.delegate = self
//        return viewController
//    }
//}

//extension TRPSDKCoordinater: ExperienceRequirementFieldVCDelegate {
//    func experienceBookingMade(_ booking: GYGBookings?) {
//        
//    }
//    
//    func experienceRequirementFieldOpenBillingVC(_ navigationController: UINavigationController?, viewController: UIViewController) {
//        let vc = makeBilling()
//        navigationController?.pushViewController(vc, animated: true)
//    }
//    
//}



//MARK: - MYTRIP
extension TRPSDKCoordinater {
    
    private func makeMyTrip() -> MyTripVC {
        let viewModel = MyTripViewModel()
        viewModel.fetchCityUseCase = cityUseCases
        let viewController = MyTripVC(viewModel: viewModel)
        viewController.delegate = self
        viewController.canBack = canBackFromMyTrip
        let upcomingTrip = makeUpcomingTrip()
        let pastTrip = makePastTrip()
        viewController.addViewControllerInPagination(upcomingTrip)
        viewController.addViewControllerInPagination(pastTrip)
        viewModel.delegate = viewController
        upcomingTrip.delegate = viewController
        pastTrip.delegate = viewController
        return viewController
    }
    
     private func makeUpcomingTrip() -> MyTripTableViewVC {
        let viewModel = MyTripTableViewViewModel(timeType: .upcomingTrip)
        let viewController = UIStoryboard.makeMyTripTableView()
        viewController.viewModel = viewModel
        viewModel.delegate = viewController
        viewModel.fetchUpcomingTripUseCase = userTripUseCases
        viewModel.deleteTripUseCase = userTripUseCases
        viewModel.observeUpcomingTripUseCase = userTripUseCases
        viewModel.start()
        return viewController
    }
    
     private func makePastTrip() -> MyTripTableViewVC {
        let viewModel = MyTripTableViewViewModel(timeType: .pastTrip)
        let viewController = UIStoryboard.makeMyTripTableView()
        viewController.viewModel = viewModel
        viewModel.delegate = viewController
        viewModel.fetchPastTripUseCase = userTripUseCases
        viewModel.deleteTripUseCase = userTripUseCases
        viewModel.observePastTripUseCase = userTripUseCases
        viewModel.start()
        return viewController
    }
    
}

// MARK: - Create Trip Coordinater
extension TRPSDKCoordinater:  TRPCreateTripCoordinaterDelegate {
    
    private func setupCreteTripCoordinater() {
        tripCreateCoordinater = TRPCreateTripCoordinater(navigationController: navigationController)
        tripCreateCoordinater?.cityUseCases = cityUseCases
        tripCreateCoordinater?.questionUseCases = questionUseCases
        tripCreateCoordinater?.companionUseCases = companionUseCases
        tripCreateCoordinater?.fetchUserTripUseCase = userTripUseCases
        tripCreateCoordinater?.delegate = self
        
    }
    
     public func trpTripCreateCoordinaterOpenMyTrip(hash: String, city: TRPCity) {
        navigationController.dismiss(animated: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: {
            self.openTripModeViewController(hash: hash, 
                                            city: city,
                                            tripRepository: self.tripCreateCoordinater?.tripRepository,
                                            tripModelRepository: self.tripCreateCoordinater?.tripModelRepository)
        })
    }
    
     public func trpTripCreateCoordinaterCleanCreateTrip() {
        if tripCreateCoordinater != nil{
            navigationController.viewControllers.removeAll(where: { (vc) -> Bool in
                if vc.isKind(of: MyTripVC.self) || vc.isKind(of: TRPTripModeVC.self) {
                    return false
                }
                else {
                    return true
                }
            })
            tripCreateCoordinater!.cleanNavigationItems()
        }
    }
    
}

// MARK: - MyTripVc Delegate
extension TRPSDKCoordinater:  MyTripVCDelegate {    
    
    public func myTripEditTrip(tripHash: String, profile: TRPTripProfile, city: TRPCity) {
        setupCreteTripCoordinater()
        tripCreateCoordinater?.start(tripHash: tripHash,
                                     tripProfile: profile,
                                     city: city)
    }
    
    
    public func myTripVCOpenUserProfile(nav: UINavigationController?, vc: UIViewController) {
        openUserProfile()
    }
    
    public func myTripOpenTrip(hash: String, city: TRPCity, arrival: String, departure: String) {
        
        let startDay = startTripWithCurentDay(arrival: arrival, departure: departure)
        openTripModeViewController(hash: hash, city: city, startDay: startDay)
    }
    
    public func myTripVCDidAppear() {
        //Memory leak engellenemek için array i boşaltıyorum.
        guard let creater = tripCreateCoordinater else { return }
        creater.cleanNavigationItems()
        tripCreateCoordinater = nil
    }
    
    public func myTripEditTrip(profile: TRPTripProfile) {
        setupCreteTripCoordinater()
    }
    
    public func createNewTripPressed(_ myTrip: MyTripVC, city: TRPCity?, destinationId: Int?) {
        setupCreteTripCoordinater()
        guard let tripCreateCoordinater = tripCreateCoordinater else {
            return
        }
//        tripCreateCoordinater.nexusTripStartDate = self.nexusStartDate
//        tripCreateCoordinater.nexusTripEndDate = self.nexusEndDate
//        tripCreateCoordinater.nexusTripMeetingPoint = self.nexusMeetingPoint
//        tripCreateCoordinater.nexusNumberOfAdults = self.nexusNumberOfAdults
//        tripCreateCoordinater.nexusNumberOfChildren = self.nexusNumberOfChildren
        tripCreateCoordinater.nexusDestinationId = destinationId
        //TRPTimelineMockCoordinator.quickTest(from: navigationController)
        tripCreateCoordinater.start(city: city)
    }
    
    
     public func myTripVCDismissButtonPressed() {
        navigationController.dismiss(animated: true, completion: nil)
    }
    
    public func myTripVCCustomNavigationButtonPressed(_ item: TRPBarButtonItem, vc: UIViewController) {
        delegate?.trpSdkCoordinaterMyTripsButtonPressed(self, item: item, navigationController: navigationController, vc: vc)
    }
    
}

// MARK: - TRPTripMode
extension TRPSDKCoordinater {
    
    private func openTripModeViewController(hash:String,
                                            city: TRPCity,
                                            startDay: Int = 0,
                                            tripRepository: TRPTripRepository? = nil,
                                            tripModelRepository: TripModelRepository? = nil) {
        
        let tripCoordinater = TRPTripModeCoordinater(navigationController: navigationController,
                                                     tripRepository: tripRepository,
                                                     tripModelRepository: tripModelRepository)
        tripCoordinater.fetchUserInfoUseCase = userInfoUseCases
    
        tripCoordinater.openTripModeVC(hash: hash, city: city, startDay: startDay)
        tripModeCoordinater = tripCoordinater
    }
    
    private func startTripWithCurentDay(arrival: String? = nil, departure: String? = nil) -> Int {
        var startDayOrder = 0
        if let ar = arrival,
            let dep = departure,
            let arrivalDate = ar.toDateWithoutUTC(format: "yyyy-MM-dd"),
            let departureDate = dep.toDateWithoutUTC(format: "yyyy-MM-dd") {
            let inDay = tripInDay(current: Date().localDate(), arrival: arrivalDate, departure: departureDate)
            if inDay.inTime && inDay.order != nil{
                startDayOrder = inDay.order ?? 0
            }
        }
        return startDayOrder
    }
    
    private func tripInDay(current: Date, arrival: Date, departure: Date) ->(inTime:Bool, order:Int?) {
        guard let difArrival = Calendar.current.dateComponents([.day], from: arrival, to: current).day,
            let difDeparture = Calendar.current.dateComponents([.day], from: current, to: departure).day else {return (false,nil)}
        if difArrival > -1 && difDeparture > -1 {
            return (true,difArrival)
        }
        return (false,nil)
    }
    
    
}

//MARK: - User Profile
extension TRPSDKCoordinater: TRPUserProfileCoordinaterDelegate {
    
    public func openUserProfile() {
        userProfileCoordinater = TRPUserProfileCoordinater(navigationController)
        userProfileCoordinater!.appInfo = getAppInfo()
        userProfileCoordinater!.questionUseCases = questionUseCases
        userProfileCoordinater!.userInfoUseCases = userInfoUseCases
        userProfileCoordinater!.companionUseCases = companionUseCases
        userProfileCoordinater!.delegate = self
        userProfileCoordinater!.start()
    }
    
    public func trpUserProfileCoordinater(userProfileData: [Int]) {}
    
    public func trpUserProfileSignOut() {
//        navigationController.dismiss(animated: true, completion: nil)
        delegate?.trpSdkCoordinaterUserSignOut(self)
    }
    
    public func trpUserDelete() {
        delegate?.trpSdkCoordinaterUserDelete(self)
    }
    
    public func getAppInfo() -> [String: String]{
        var infos = [String:String]()
        if let info = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
            infos["App"] = info
        }
        if let core = CoreKitInfo().version() {
            infos["Core Kit"] = core
        }
        if let restKit = RestKitInfo().version() {
            infos["Rest Kit"] = restKit
        }
        if let core = UIKitInfo().version() {
            infos["UI Kit"] = core
        }
        return infos
    }
}

//MARK: - HELPER
extension TRPSDKCoordinater {
    private func checkAllApiKey() {
        let keys: [TRPApiKeys] = [.trpGooglePlace,.mglMapboxAccessToken]
        let missingApiKey = TRPApiKeyController.checkMissingApiKeys(keys)
        if missingApiKey.count > 0 {
            let missingValus = missingApiKey.toString(", ")
            Log.e("Could not find '\(missingValus)' key in Info.plist")
        }
    }

}

// MARK: - Onboarding
extension TRPSDKCoordinater {

    /// Shows the onboarding bottom sheet if needed (non-blocking)
    /// - Parameter presenter: The view controller to present the onboarding from
    private func showOnboardingIfNeeded(from presenter: UIViewController) {
        guard TRPOnboardingViewModel.shouldShowOnboarding() else { return }

        // Small delay to ensure the presenter is fully visible
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            let viewModel = TRPOnboardingViewModel()
            let onboardingVC = TRPOnboardingVC(viewModel: viewModel)

            // Both Continue and Skip just dismiss onboarding, flow continues
            presenter.presentVCWithDynamicHeight(
                onboardingVC,
                prefersGrabberVisible: false,
                isDimmed: true
            )
        }
    }

    /// Shows onboarding if needed, then calls completion. If not needed, calls completion immediately.
    /// Used for splash flows where we need to wait for onboarding before proceeding.
    /// - Parameter completion: Closure to execute after onboarding is dismissed (or immediately if not needed)
    private func showOnboardingThenProceed(completion: @escaping () -> Void) {
        guard TRPOnboardingViewModel.shouldShowOnboarding() else {
            // No onboarding needed, proceed immediately
            completion()
            return
        }

        // Get the current visible view controller to present from
        guard let presenter = navigationController.visibleViewController else {
            completion()
            return
        }

        // Small delay to ensure the presenter is fully visible
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            let viewModel = TRPOnboardingViewModel()
            let onboardingVC = TRPOnboardingVC(viewModel: viewModel)

            // Both Continue and Skip proceed with normal flow
            onboardingVC.onContinue = {
                completion()
            }
            onboardingVC.onSkip = {
                completion()
            }

            presenter.presentVCWithDynamicHeight(
                onboardingVC,
                prefersGrabberVisible: false,
                isDimmed: true
            )
        }
    }
}

// MARK: - TRPTimelineItineraryVCDelegate

extension TRPSDKCoordinater: TRPTimelineItineraryVCDelegate {

    public func timelineItineraryFilterPressed(_ viewController: TRPTimelineItineraryVC) {
        // Filter functionality
    }

    public func timelineItineraryAddPlansPressed(_ viewController: TRPTimelineItineraryVC) {
        // Add plans functionality
    }

    public func timelineItineraryDidSelectStep(_ viewController: TRPTimelineItineraryVC, step: TRPTimelineStep) {
        guard let poi = step.poi else { return }
        let dateRange = viewController.viewModel.getTripDateRange()
        let detailVM = TimelinePoiDetailViewModel(poi: poi,
                                                  tripStartDate: dateRange?.start,
                                                  tripEndDate: dateRange?.end)
        let detailVC = TimelinePoiDetailViewController(viewModel: detailVM)
        viewController.navigationController?.pushViewController(detailVC, animated: true)
    }

    public func timelineItineraryDidSelectBookedActivity(_ viewController: TRPTimelineItineraryVC, segment: TRPTimelineSegment) {
        guard let activityId = segment.additionalData?.activityId else { return }
        // Normalize to the bare product id so the host receives the same shape
        // it gets from the cell-delegate paths in TRPTimelineItineraryVC.
        TRPCoreKit.shared.delegate?.trpCoreKitDidRequestActivityDetail(activityId: activityId.cleanedAsActivityId())
    }

    public func timelineItineraryAddButtonPressed(_ viewController: TRPTimelineItineraryVC, atSectionIndex: Int) {
        // Add button functionality
    }

    public func timelineItineraryChangeTimePressed(_ viewController: TRPTimelineItineraryVC, step: TRPTimelineStep) {
        // Change time functionality
    }

    public func timelineItineraryRemoveStepPressed(_ viewController: TRPTimelineItineraryVC, step: TRPTimelineStep) {
        // Remove step functionality
    }

    public func timelineItineraryDidRequestActivityReservation(_ viewController: TRPTimelineItineraryVC, activityId: String, date: Date) {
        TRPCoreKit.shared.delegate?.trpCoreKitDidRequestActivityReservation(activityId: activityId, date: date)
    }
}

