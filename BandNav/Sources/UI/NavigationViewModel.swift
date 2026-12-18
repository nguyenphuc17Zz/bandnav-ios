import Foundation
import SwiftUI
import Combine
import CoreLocation
import UIKit

struct ArrivalSummary: Equatable, Sendable {
    let destinationName: String
    let destinationAddress: String
    let coordinate: Coordinate
    let totalDistanceMeters: Double
    let elapsedSeconds: TimeInterval
    let wasSimulated4x: Bool
    let wasIdleAutoStop: Bool
}

struct BandAlertRecord: Identifiable, Equatable, Sendable {
    let id: UUID
    let timestamp: Date
    let eventLabel: String
    let title: String
    let body: String
    let doublePulse: Bool
    let replacedPrevious: Bool
    let deltaSeconds: TimeInterval?

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        eventLabel: String,
        title: String,
        body: String,
        doublePulse: Bool,
        replacedPrevious: Bool,
        deltaSeconds: TimeInterval?
    ) {
        self.id = id
        self.timestamp = timestamp
        self.eventLabel = eventLabel
        self.title = title
        self.body = body
        self.doublePulse = doublePulse
        self.replacedPrevious = replacedPrevious
        self.deltaSeconds = deltaSeconds
    }

    var isTooCloseWarning: Bool {
        guard let delta = deltaSeconds else { return false }
        return delta < 3.5
    }
}

enum RandomTestMode: String, Equatable, Sendable {
    case aroundMe
    case hcmcComplex
    case offlineStress

    var label: String {
        switch self {
        case .aroundMe: return "Random quanh bạn"
        case .hcmcComplex: return "Random TP.HCM"
        case .offlineStress: return "Stress-Test 5 thế khó"
        }
    }
}

@MainActor
final class NavigationViewModel: ObservableObject {

    // MARK: - Persisted State & Settings

    @Published var settings: NavSettings {
        didSet {
            store.saveSettings(settings)
            engine?.settings = settings
            updateIdleTimer()
        }
    }
    @Published var googleAPIKey: String {
        didSet {
            keychain.googleAPIKey = googleAPIKey
        }
    }
    @Published private(set) var savedPlaces: [SavedPlace]
    @Published private(set) var recentDestinations: [RecentDestination]
    @Published private(set) var googleQuota: GoogleQuotaTracker

    // MARK: - UI Flow State

    @Published var searchQuery: String = ""
    @Published private(set) var searchResults: [ResolvedDestination] = []
    @Published private(set) var activePOICategory: QuickPOICategory?
    @Published private(set) var isSearching: Bool = false
    @Published private(set) var isComputingRoutes: Bool = false
    @Published private(set) var hasClipboardURLHint: Bool = false

    @Published private(set) var previewDestination: ResolvedDestination?
    @Published private(set) var candidateRoutes: [NavigationRoute] = []
    @Published var selectedRouteIndex: Int = 0
    @Published private(set) var routingNoticeBanner: String?

    @Published private(set) var activeRoute: NavigationRoute?
    @Published private(set) var activeSnapshot: NavigationSnapshot?
    @Published private(set) var liveCoordinate: Coordinate?
    @Published private(set) var liveHeading: Double = 0
    @Published private(set) var bandPulseTick: Int = 0
    @Published private(set) var lastBandPayload: BandAlertPayload?
    @Published private(set) var bandAlertHistory: [BandAlertRecord] = []
    @Published private(set) var arrivalSummary: ArrivalSummary?
    @Published private(set) var telemetryLog: [String] = []
    @Published private(set) var isSimulating4x: Bool = false
    @Published private(set) var isRerouting: Bool = false
    @Published private(set) var isLoadingRandomTest: Bool = false
    @Published private(set) var lastRandomTestMode: RandomTestMode = .aroundMe

    @Published var showSettings: Bool = false
    @Published var showAddPlaceSheet: Bool = false
    @Published var errorMessage: String?
    @Published var toastMessage: String?

    // MARK: - Services

    let locationService = LocationService()
    let simulator = RouteSimulatorService()
    let notifier = BandNotifier.shared
    let remoteControl = RemoteControlService()
    let voiceCoach = VoiceCoachService.shared

    private let store = SavedPlacesStore.shared
    private let keychain = KeychainStore.shared
    private let linkResolver = LinkResolverService()
    private let routingService = RoutingService()

    private var engine: TurnByTurnEngine?
    private var navigationStartDate: Date?
    private var searchDebounceTask: Task<Void, Never>?
    private var gpsWatchdogTimer: Timer?
    private var lastLockScreenUpdateDate: Date = .distantPast
    private var lastTelemetryLogDate: Date = .distantPast
    private var clipboardHintDismissedChangeCount: Int = -1
    private var lastNonOffVoiceMode: VoiceMode = .headphonesOnly
    private var cancellables = Set<AnyCancellable>()

    init() {
        self.settings = store.loadSettings()
        self.googleAPIKey = keychain.googleAPIKey
        self.savedPlaces = store.loadSavedPlaces()
        self.recentDestinations = store.loadRecents()
        self.googleQuota = store.loadGoogleQuota()

        // Forward nested ObservableObject changes so HomeView/ActiveNavigationView update immediately
        locationService.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        notifier.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        simulator.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        remoteControl.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        wireCallbacks()
    }

    var preferredColorScheme: ColorScheme? {
        switch settings.appearance {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var isMotorbikeMode: Bool {
        settings.avoidHighways && settings.avoidTolls
    }

    func toggleAppearanceQuick(currentScheme: ColorScheme) {
        settings.appearance = (currentScheme == .light) ? .dark : .light
    }

    func setMapStyle(_ style: MapDisplayStyle) {
        guard settings.mapStyle != style else { return }
        settings.mapStyle = style
    }

    func toggleLiveTraffic() {
        settings.showLiveTraffic.toggle()
        showToast(settings.showLiveTraffic ? "Đã BẬT hiển thị kẹt xe trực tiếp" : "Đã TẮT hiển thị kẹt xe")
    }

    func toggleQuickVoiceMute() {
        if settings.voiceMode == .off {
            settings.voiceMode = lastNonOffVoiceMode
            showToast("Đã bật giọng nói (\(settings.voiceMode.displayName))")
        } else {
            lastNonOffVoiceMode = settings.voiceMode
            settings.voiceMode = .off
            voiceCoach.stopSpeaking()
            showToast("Đã tắt giọng nói")
        }
    }

    var selectedCandidateRoute: NavigationRoute? {
        guard candidateRoutes.indices.contains(selectedRouteIndex) else { return candidateRoutes.first }
        return candidateRoutes[selectedRouteIndex]
    }

    var minAlertSpacingSeconds: Double? {
        bandAlertHistory.compactMap(\.deltaSeconds).min()
    }

    var alertCollisionCount: Int {
        bandAlertHistory.filter(\.isTooCloseWarning).count
    }

    // MARK: - Lifecycle & Incoming URL (bandnav://)

    func onAppBecameActive() {
        locationService.requestOneShotFix()
        Task { await notifier.refreshAuthorizationStatus() }
        googleQuota = store.loadGoogleQuota()
        detectClipboardURLSilently()
        updateIdleTimer()
    }

    /// Handles `bandnav://go?input=...` (from Apple Shortcut) and `bandnav://place?name=...`.
    func handleIncomingURL(_ url: URL) {
        guard url.scheme?.lowercased() == "bandnav" else { return }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let host = url.host?.lowercased() ?? ""

        if host == "place",
           let name = components?.queryItems?.first(where: { $0.name.lowercased() == "name" })?.value {
            if let place = savedPlaces.first(where: { $0.name.localizedCaseInsensitiveContains(name) }) {
                selectSavedPlace(place)
                return
            }
        }

        let inputParam = components?.queryItems?.first(where: {
            ["input", "url", "q", "text"].contains($0.name.lowercased())
        })?.value

        if let raw = inputParam?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            resolveAndPreview(input: raw, autoStartIfAllowed: false)
        }
    }

    /// Uses iOS 15+ `detectedPatterns(for:)` with key path to detect a URL in clipboard WITHOUT triggering the paste dialog.
    func detectClipboardURLSilently() {
        let pasteboard = UIPasteboard.general
        if pasteboard.changeCount == clipboardHintDismissedChangeCount {
            hasClipboardURLHint = false
            return
        }
        guard pasteboard.hasURLs || pasteboard.hasStrings else {
            hasClipboardURLHint = false
            return
        }
        Task {
            do {
                let patterns = try await pasteboard.detectedPatterns(for: [\.probableWebURL])
                self.hasClipboardURLHint = patterns.contains(\.probableWebURL)
            } catch {
                self.hasClipboardURLHint = false
            }
        }
    }

    func dismissClipboardHint() {
        clipboardHintDismissedChangeCount = UIPasteboard.general.changeCount
        hasClipboardURLHint = false
    }

    func useClipboardLink() {
        let text = UIPasteboard.general.string ?? UIPasteboard.general.url?.absoluteString ?? ""
        dismissClipboardHint()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "Không đọc được link trong bộ nhớ tạm."
            return
        }
        resolveAndPreview(input: trimmed, autoStartIfAllowed: false)
    }

    func handlePastedStrings(_ strings: [String]) {
        // Join ALL non-empty pasted items (Google Maps iOS often places [Title, URL] as 2 separate pasteboard items!)
        let combined = strings
            .map { GoogleMapsLinkParser.sanitizePastedText($0) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        guard !combined.isEmpty else {
            showToast("Bộ nhớ tạm đang trống.")
            return
        }
        dismissClipboardHint()
        activePOICategory = nil
        searchQuery = ""
        searchResults = []
        resolveAndPreview(input: combined, autoStartIfAllowed: false)
    }

    // MARK: - Search & Route Preview

    func onSearchQueryChanged(_ newValue: String, previousValue: String = "") {
        searchDebounceTask?.cancel()
        let trimmed = GoogleMapsLinkParser.sanitizePastedText(newValue)
        if let activePOI = activePOICategory, trimmed != activePOI.label {
            activePOICategory = nil
        }
        guard trimmed.count >= 2 else {
            searchResults = []
            isSearching = false
            return
        }

        // Smart Auto-Resolve: if the user just pasted a Google/Apple Maps link or coordinates into the box,
        // skip the extra button tap and open Route Preview immediately!
        if GoogleMapsLinkParser.looksLikeMapLinkOrCoords(trimmed) {
            searchResults = []
            isSearching = false
            let deltaChars = newValue.count - previousValue.count
            if deltaChars >= 8 {
                dismissClipboardHint()
                searchQuery = ""
                resolveAndPreview(input: trimmed, autoStartIfAllowed: false)
            }
            return
        }

        searchDebounceTask = Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            isSearching = true
            do {
                let items = try await linkResolver.searchPlaces(
                    query: trimmed,
                    near: locationService.latestCoordinate,
                    limit: 6
                )
                guard !Task.isCancelled else { return }
                searchResults = items
            } catch {
                if !Task.isCancelled { searchResults = [] }
            }
            isSearching = false
        }
    }

    func searchQuickPOI(_ category: QuickPOICategory) {
        searchDebounceTask?.cancel()
        if activePOICategory == category && !searchResults.isEmpty {
            activePOICategory = nil
            searchQuery = ""
            searchResults = []
            return
        }
        activePOICategory = category
        searchQuery = category.label
        isSearching = true

        searchDebounceTask = Task {
            let origin: Coordinate?
            if let cached = locationService.latestCoordinate {
                origin = cached
            } else {
                origin = await locationService.acquireQuickFix(timeoutSeconds: 3.0)
            }
            guard !Task.isCancelled else { return }
            do {
                let items = try await linkResolver.searchPlaces(
                    query: category.searchQuery,
                    near: origin,
                    limit: 6
                )
                guard !Task.isCancelled else { return }
                searchResults = items
                if items.isEmpty {
                    showToast("Không tìm thấy \(category.label.lowercased()) gần vị trí của bạn.")
                }
            } catch {
                if !Task.isCancelled {
                    searchResults = []
                    showToast("Không tải được danh sách \(category.label.lowercased()).")
                }
            }
            isSearching = false
        }
    }

    func clearSearch() {
        searchDebounceTask?.cancel()
        activePOICategory = nil
        searchQuery = ""
        searchResults = []
        isSearching = false
    }

    func submitSearchBar() {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        activePOICategory = nil
        searchResults = []
        resolveAndPreview(input: trimmed, autoStartIfAllowed: false)
    }

    func selectSearchResult(_ destination: ResolvedDestination) {
        activePOICategory = nil
        searchQuery = ""
        searchResults = []
        loadRoutePreview(to: destination, autoStart: false)
    }

    func selectSavedPlace(_ place: SavedPlace) {
        let dest = ResolvedDestination(name: place.name, address: place.address, coordinate: place.coordinate, source: .savedPlace)
        loadRoutePreview(to: dest, autoStart: settings.instantStartForSavedPlaces)
    }

    func selectRecentDestination(_ recent: RecentDestination) {
        let dest = ResolvedDestination(name: recent.name, address: recent.address, coordinate: recent.coordinate, source: .googleMapsPin)
        loadRoutePreview(to: dest, autoStart: false)
    }

    func resolveAndPreview(input: String, autoStartIfAllowed: Bool) {
        if activeRoute != nil {
            stopNavigation(clearAlerts: false, returnToHome: false)
        }
        isComputingRoutes = true
        routingNoticeBanner = nil

        Task {
            do {
                guard let origin = await acquireOriginCoordinate() else {
                    isComputingRoutes = false
                    errorMessage = "Chưa lấy được vị trí GPS hiện tại. Hãy bật Dịch vụ định vị cho BandNav và thử lại."
                    return
                }
                let destination = try await linkResolver.resolve(input: input, near: origin)
                await computeAndShowRoutes(from: origin, to: destination, autoStart: autoStartIfAllowed)
            } catch {
                isComputingRoutes = false
                errorMessage = error.localizedDescription
            }
        }
    }

    func loadRoutePreview(to destination: ResolvedDestination, autoStart: Bool) {
        if activeRoute != nil {
            stopNavigation(clearAlerts: false, returnToHome: false)
        }
        isComputingRoutes = true
        routingNoticeBanner = nil

        Task {
            guard let origin = await acquireOriginCoordinate() else {
                isComputingRoutes = false
                errorMessage = "Chưa lấy được vị trí GPS hiện tại. Hãy bật Dịch vụ định vị cho BandNav và thử lại."
                return
            }
            await computeAndShowRoutes(from: origin, to: destination, autoStart: autoStart)
        }
    }

    /// Resolves a precision pin chosen or adjusted directly on the 3D map (Grab/Be style) and computes routes.
    func pickMapPinDestination(coordinate: Coordinate, keepExistingName: String? = nil) {
        if activeRoute != nil {
            stopNavigation(clearAlerts: false, returnToHome: false)
        }
        isComputingRoutes = true
        routingNoticeBanner = nil

        Task {
            guard let origin = await acquireOriginCoordinate() else {
                isComputingRoutes = false
                errorMessage = "Chưa lấy được vị trí GPS hiện tại. Hãy bật Dịch vụ định vị cho BandNav và thử lại."
                return
            }
            let dest = await linkResolver.resolveCoordinate(
                coordinate,
                preferredLabel: keepExistingName,
                source: .manualMapPin
            )
            await computeAndShowRoutes(from: origin, to: dest, autoStart: false)
        }
    }

    func toggleQuickMotorbikeAvoidance() {
        setMotorbikeMode(!isMotorbikeMode)
    }

    func setMotorbikeMode(_ motorbike: Bool) {
        guard isMotorbikeMode != motorbike else { return }
        settings.avoidHighways = motorbike
        settings.avoidTolls = motorbike
        if let dest = previewDestination {
            loadRoutePreview(to: dest, autoStart: false)
        }
    }

    func closePreview() {
        previewDestination = nil
        candidateRoutes = []
        selectedRouteIndex = 0
        routingNoticeBanner = nil
    }

    private func computeAndShowRoutes(
        from origin: Coordinate,
        to destination: ResolvedDestination,
        autoStart: Bool
    ) async {
        do {
            let outcome = try await routingService.computeRoutes(from: origin, to: destination, settings: settings)
            googleQuota = store.loadGoogleQuota()

            if outcome.fellBackFromQuotaCap {
                routingNoticeBanner = "Đã chạm trần an toàn \(settings.googleMonthlySoftCap) lượt Google/tháng — tự chuyển sang Apple MapKit miễn phí."
            } else if let gErr = outcome.fellBackFromGoogleError {
                routingNoticeBanner = "Google Routes tạm lỗi, đã tự chuyển sang Apple MapKit (\(gErr))."
            } else {
                routingNoticeBanner = nil
            }

            previewDestination = destination
            candidateRoutes = outcome.routes
            selectedRouteIndex = 0
            isComputingRoutes = false

            if autoStart, let first = outcome.routes.first {
                startNavigation(route: first, simulate4x: false)
            }
        } catch {
            isComputingRoutes = false
            errorMessage = "Không tính được tuyến đường: \(error.localizedDescription)"
        }
    }

    /// Acquires real GPS fix quickly (up to 5s via active updates) — never silently falls back to a fake city center.
    private func acquireOriginCoordinate() async -> Coordinate? {
        return await locationService.acquireQuickFix(timeoutSeconds: 5.0)
    }

    // MARK: - Active Navigation Lifecycle

    func startSelectedRoute(simulate4x: Bool, lockScreenCountdown: Bool = false) {
        guard let route = selectedCandidateRoute else { return }
        startNavigation(route: route, simulate4x: simulate4x, lockScreenCountdown: lockScreenCountdown)
    }

    func startNavigation(
        route: NavigationRoute,
        simulate4x: Bool,
        lockScreenCountdown: Bool = false
    ) {
        stopNavigation(clearAlerts: true, returnToHome: false)

        Task {
            _ = await notifier.requestAuthorization()
        }

        if !simulate4x {
            recentDestinations = store.recordRecent(
                name: route.destinationName,
                address: route.destinationAddress ?? "",
                coordinate: route.destinationCoordinate
            )
        }

        let navEngine = TurnByTurnEngine(route: route, settings: settings)
        self.engine = navEngine
        self.activeRoute = route
        self.arrivalSummary = nil
        self.bandAlertHistory = []
        self.lastBandPayload = nil
        self.navigationStartDate = Date()
        self.isSimulating4x = simulate4x
        let initialSnap = navEngine.startSnapshot()
        self.activeSnapshot = initialSnap
        self.liveCoordinate = route.steps.first?.startCoordinate ?? locationService.latestCoordinate
        if route.polyline.count >= 2 {
            self.liveHeading = route.polyline[0].bearing(to: route.polyline[1])
        } else {
            self.liveHeading = locationService.latestHeading
        }

        if settings.bandRemoteControlEnabled {
            let initialPayload = BandNotificationFormatter.formatOnDemand(snapshot: initialSnap, settings: settings)
            remoteControl.start(
                initialTitle: initialPayload.title,
                initialSubtitle: initialSnap.toRoadName ?? route.destinationName
            )
        }

        if simulate4x {
            let countdown = lockScreenCountdown ? 4 : 0
            if countdown > 0 {
                showToast("Khóa màn hình iPhone ngay! Bắt đầu sau \(countdown) giây…")
            } else {
                showToast("Chạy thử \(simulator.speedMode.shortLabel) — vào cua <=160m tự phanh 1x, quẹo xong tự vọt lại!")
            }
            simulator.start(
                route: route,
                remoteControlActive: settings.bandRemoteControlEnabled,
                lockCountdownSeconds: countdown
            )
        } else {
            locationService.startNavigationTracking()
            startGPSWatchdog()
        }
        recordTelemetry("START \(simulate4x ? "SIM" : "LIVE") \(route.destinationName) (\(route.steps.count) bước)")
        updateIdleTimer()
    }

    /// 1-tap Random / Stress-Test Route launcher (ALWAYS uses free Apple MapKit — zero Google API quota!).
    func startRandomTest(mode: RandomTestMode, lockScreenCountdown: Bool = false) {
        guard !isLoadingRandomTest else { return }
        lastRandomTestMode = mode
        showSettings = false

        if mode == .offlineStress {
            let stressRoute = SampleTestRouteBuilder.buildSaigonStressRoute()
            startNavigation(route: stressRoute, simulate4x: true, lockScreenCountdown: lockScreenCountdown)
            return
        }

        isLoadingRandomTest = true
        Task {
            defer { isLoadingRandomTest = false }
            let route: NavigationRoute

            switch mode {
            case .aroundMe:
                if let origin = await locationService.acquireQuickFix(timeoutSeconds: 2.5) {
                    if let realRoute = await computeRandomAppleRoute(near: origin) {
                        route = realRoute
                    } else {
                        route = SampleTestRouteBuilder.buildRandomOfflineRoute(anchor: origin)
                    }
                } else {
                    route = SampleTestRouteBuilder.buildRandomOfflineRoute()
                }

            case .hcmcComplex:
                if let hcmcRoute = await computeRandomHCMCComplexRoute() {
                    route = hcmcRoute
                } else {
                    route = SampleTestRouteBuilder.buildRandomOfflineRoute()
                }

            case .offlineStress:
                route = SampleTestRouteBuilder.buildSaigonStressRoute()
            }

            startNavigation(route: route, simulate4x: true, lockScreenCountdown: lockScreenCountdown)
        }
    }

    func rerollRandomTest() {
        let nextMode: RandomTestMode = (lastRandomTestMode == .offlineStress) ? .hcmcComplex : lastRandomTestMode
        startRandomTest(mode: nextMode, lockScreenCountdown: false)
    }

    private func computeRandomAppleRoute(near origin: Coordinate) async -> NavigationRoute? {
        for _ in 0..<3 {
            let targetCoord = SampleTestRouteBuilder.randomCoordinate(near: origin, minMeters: 1300.0, maxMeters: 2900.0)
            let dest = ResolvedDestination(
                name: "Điểm Random quanh bạn",
                address: "Tuyến test ngẫu nhiên (Apple MapKit)",
                coordinate: targetCoord,
                source: .manualMapPin
            )
            if let r = try? await routingService.computeFreeAppleRoute(from: origin, to: dest, settings: settings),
               r.steps.count >= 2 && r.distanceMeters >= 650.0 {
                return r
            }
        }
        return nil
    }

    private func computeRandomHCMCComplexRoute() async -> NavigationRoute? {
        for _ in 0..<3 {
            let pair = SampleTestRouteBuilder.randomHCMCComplexPair()
            let dest = ResolvedDestination(
                name: pair.destination.name,
                address: pair.destination.address,
                coordinate: pair.destination.coordinate,
                source: .manualMapPin
            )
            if let r = try? await routingService.computeFreeAppleRoute(
                from: pair.origin.coordinate,
                to: dest,
                settings: settings
            ), r.steps.count >= 2 {
                return r
            }
        }
        return nil
    }

    // MARK: - Interactive Simulator Lab Actions

    func cycleSimulatorSpeed() {
        simulator.cycleSpeedMode()
        let tag = simulator.speedMode.shortLabel
        if simulator.speedMode != .x1 && simulator.isAutoCornerBrakeEnabled && simulator.isSlowingForCorner {
            showToast("Tốc độ đường thẳng: \(tag) (hết cua này tự vọt lại \(tag)!)")
        } else if simulator.speedMode != .x1 && simulator.isAutoCornerBrakeEnabled {
            showToast("Tốc độ \(tag) (tự phanh 1x khi <= 160m trước cua)")
        } else {
            showToast("Tốc độ \(tag)")
        }
        recordTelemetry("SIM mode -> \(tag)")
    }

    func toggleSimulatorAutoCornerBrake() {
        simulator.toggleAutoCornerBrake()
        let msg = simulator.isAutoCornerBrakeEnabled
            ? "Đã BẬT tự phanh 1x khi vào cua <= 160m"
            : "Đã TẮT phanh cua — chạy xuyên suốt \(simulator.speedMode.shortLabel)"
        showToast(msg)
        recordTelemetry("SIM corner-brake -> \(simulator.isAutoCornerBrakeEnabled ? "ON" : "OFF")")
    }

    func toggleSimulatorRedLight() {
        simulator.toggleRedLightPause()
        let msg = simulator.isPausedRedLight
            ? "Giả lập dừng đèn đỏ (0 km/h) — Band sẽ im lặng 100%"
            : "Tiếp tục chạy mô phỏng"
        showToast(msg)
        recordTelemetry(simulator.isPausedRedLight ? "SIM red-light pause" : "SIM resume")
    }

    func toggleSimulatorGPSJitter() {
        simulator.toggleGPSJitter()
        let msg = simulator.isGPSJitterEnabled
            ? "Đã BẬT nhiễu GPS hẻm sâu (±12–22m) — chấm vàng là GPS gốc!"
            : "Đã TẮT nhiễu GPS"
        showToast(msg)
        recordTelemetry("SIM GPS jitter -> \(simulator.isGPSJitterEnabled ? "ON" : "OFF")")
    }

    func simulatorInjectTunnelBlackout() {
        simulator.injectTunnelBlackout()
        showToast("Giả lập chui hầm mất GPS 3 giây → kiểm tra thẻ MẤT GPS!")
        recordTelemetry("SIM inject TUNNEL GPS BLACKOUT")
    }

    func skipSimulatorAlertReadPacing() {
        simulator.skipAlertReadPacing()
    }

    func cancelLockCountdownAndStartNow() {
        simulator.cancelLockCountdownAndStartNow()
    }

    func scrubSimulator(toFraction fraction: Double) {
        let target = simulator.scrub(toFraction: fraction)
        engine?.repositionForSimulation(toStepIndex: target.stepIndex, progressMeters: target.meters, now: Date())
        simulator.emitCurrentSeekFix()
        recordTelemetry("SIM scrub -> \(Int(target.meters))m (S#\(target.stepIndex + 1))")
    }

    func simulatorJumpToPreviousTurn() {
        let curIdx = activeSnapshot?.currentStepIndex ?? 0
        let target = simulator.jumpToPreviousTurn(currentStepIndex: curIdx)
        engine?.repositionForSimulation(toStepIndex: target.stepIndex, progressMeters: target.meters, now: Date())
        simulator.emitCurrentSeekFix()
        showToast("Đã tua lại trước khúc cua (Bước \(target.stepIndex + 1))")
        recordTelemetry("SIM jump PREV -> S#\(target.stepIndex + 1) @ \(Int(target.meters))m")
    }

    func simulatorJumpToNextTurn() {
        let curIdx = activeSnapshot?.currentStepIndex ?? 0
        let target = simulator.jumpToNextTurn(currentStepIndex: curIdx)
        engine?.repositionForSimulation(toStepIndex: target.stepIndex, progressMeters: target.meters, now: Date())
        simulator.emitCurrentSeekFix()
        showToast("Đã nhảy tới gần khúc cua kế tiếp")
        recordTelemetry("SIM jump NEXT -> S#\(target.stepIndex + 1) @ \(Int(target.meters))m")
    }

    func simulatorJumpToTurnStep(_ tappedStepIndex: Int) {
        let target = simulator.jumpToTurnStep(tappedStepIndex)
        engine?.repositionForSimulation(toStepIndex: target.stepIndex, progressMeters: target.meters, now: Date())
        simulator.emitCurrentSeekFix()
        showToast("Đã nhảy tới trước bước #\(tappedStepIndex + 1)")
        recordTelemetry("SIM jump STEP #\(tappedStepIndex + 1) -> S#\(target.stepIndex + 1) @ \(Int(target.meters))m")
    }

    func simulatorInjectOffRoute() {
        simulator.injectOffRouteTest()
        showToast("Giả lập lệch đường 75m (3 nhịp) → sẽ tự tính lại tuyến!")
        recordTelemetry("SIM inject OFF-ROUTE 75m")
    }

    func simulatorInjectWrongWay() {
        simulator.injectWrongWayTest()
        showToast("Giả lập chạy ngược chiều 180° (3 nhịp) → Viterbi sẽ tính lại tuyến!")
        recordTelemetry("SIM inject WRONG-WAY 180°")
    }

    func stopNavigation(clearAlerts: Bool = false, returnToHome: Bool = true) {
        simulator.stop()
        locationService.stopNavigationTracking()
        stopGPSWatchdog()
        remoteControl.stop()
        voiceCoach.stopSpeaking()
        if clearAlerts {
            notifier.clearDeliveredNavigationAlerts()
        }

        engine = nil
        navigationStartDate = nil
        activeRoute = nil
        activeSnapshot = nil
        arrivalSummary = nil
        liveCoordinate = nil
        isSimulating4x = false
        isRerouting = false
        if returnToHome {
            previewDestination = nil
            candidateRoutes = []
            selectedRouteIndex = 0
            routingNoticeBanner = nil
        }
        updateIdleTimer()
    }

    func resendCurrentAlertToBand() {
        guard let snap = activeSnapshot else { return }
        let payload = BandNotificationFormatter.formatOnDemand(snapshot: snap, settings: settings)
        deliverToBandAndVoice(payload, eventLabel: "BẮN LẠI", isStraightHeartbeat: false)
        showToast("Đã bắn lại chỉ đường lên Band 11 Pro")
    }

    func triggerManualReroute() {
        guard let route = activeRoute, !isRerouting else { return }
        let origin: Coordinate
        if let loc = locationService.latestCoordinate, !isSimulating4x {
            origin = loc
        } else {
            origin = route.steps.first?.startCoordinate ?? route.destinationCoordinate
        }
        performReroute(from: origin, destinationName: route.destinationName, destinationAddress: route.destinationAddress, destinationCoord: route.destinationCoordinate)
    }

    func dismissArrivalAndReturnHome() {
        stopNavigation(clearAlerts: false, returnToHome: true)
    }

    private func completeNavigationWithArrival(route: NavigationRoute, wasIdleAutoStop: Bool) {
        guard arrivalSummary == nil else { return }

        // Stop GPS & background tracking immediately to preserve iPhone battery
        simulator.stop()
        locationService.stopNavigationTracking()
        stopGPSWatchdog()
        remoteControl.stop()
        engine = nil
        isRerouting = false

        let realElapsed = max(1, Date().timeIntervalSince(navigationStartDate ?? Date()))
        let displayElapsed = isSimulating4x ? route.durationSeconds : realElapsed
        arrivalSummary = ArrivalSummary(
            destinationName: route.destinationName,
            destinationAddress: route.destinationAddress ?? "",
            coordinate: route.destinationCoordinate,
            totalDistanceMeters: route.distanceMeters,
            elapsedSeconds: displayElapsed,
            wasSimulated4x: isSimulating4x,
            wasIdleAutoStop: wasIdleAutoStop
        )
        updateIdleTimer()
    }

    private func updateIdleTimer() {
        let shouldKeepAwake = settings.keepPhoneScreenAwake && activeRoute != nil && arrivalSummary == nil
        UIApplication.shared.isIdleTimerDisabled = shouldKeepAwake
    }

    // MARK: - Saved Places Management

    func isPlaceSaved(coordinate: Coordinate) -> Bool {
        savedPlaces.contains { $0.coordinate.distance(to: coordinate) <= 35.0 }
    }

    func toggleBookmark(for destination: ResolvedDestination) {
        toggleBookmark(
            name: destination.name,
            address: destination.address,
            coordinate: destination.coordinate
        )
    }

    func toggleBookmark(name: String, address: String, coordinate: Coordinate) {
        if let existingIdx = savedPlaces.firstIndex(where: { $0.coordinate.distance(to: coordinate) <= 35.0 }) {
            let removed = savedPlaces.remove(at: existingIdx)
            store.saveSavedPlaces(savedPlaces)
            showToast("Đã bỏ lưu \"\(removed.name)\"")
            return
        }

        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = cleanName.isEmpty ? "Địa điểm quen" : cleanName
        let place = SavedPlace(
            name: title,
            address: address.isEmpty ? title : address,
            iconName: "star.fill",
            coordinate: coordinate
        )
        savedPlaces.append(place)
        store.saveSavedPlaces(savedPlaces)
        showToast("Đã lưu \"\(title)\" vào Địa điểm quen")
    }

    func addSavedPlace(name: String, iconName: String, input: String, useCurrentLocation: Bool) async throws {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw LinkResolverError.emptyInput
        }

        let resolved: ResolvedDestination
        if useCurrentLocation {
            guard let coord = await acquireOriginCoordinate() else {
                throw LinkResolverError.notFound("Vị trí GPS hiện tại")
            }
            resolved = try await linkResolver.resolve(
                input: "\(coord.latitude), \(coord.longitude)",
                near: coord
            )
        } else {
            resolved = try await linkResolver.resolve(input: input, near: locationService.latestCoordinate)
        }

        let place = SavedPlace(
            name: trimmedName,
            address: resolved.address.isEmpty ? resolved.name : resolved.address,
            iconName: iconName,
            coordinate: resolved.coordinate
        )
        savedPlaces.append(place)
        store.saveSavedPlaces(savedPlaces)
    }

    func deleteSavedPlace(_ place: SavedPlace) {
        savedPlaces.removeAll { $0.id == place.id }
        store.saveSavedPlaces(savedPlaces)
    }

    func clearRecents() {
        store.clearRecents()
        recentDestinations = []
    }

    // MARK: - Settings Test Utilities

    func triggerTestBuzz(doublePulseSample: Bool) {
        Task {
            let granted = await notifier.requestAuthorization()
            guard granted else {
                errorMessage = "Vui lòng bật quyền Thông báo cho BandNav trong Cài đặt iPhone."
                return
            }
            notifier.scheduleTestBuzz(settings: settings, doublePulseSample: doublePulseSample)
            showToast("Sẽ rung sau 3 giây — hãy khóa màn hình iPhone ngay!")
        }
    }

    func triggerFontTest() {
        Task {
            let granted = await notifier.requestAuthorization()
            guard granted else {
                errorMessage = "Vui lòng bật quyền Thông báo cho BandNav trong Cài đặt iPhone."
                return
            }
            notifier.scheduleFontTest(style: settings.symbolStyle)
            showToast("Sẽ gửi thẻ kiểm tra ký tự sau 3 giây — khóa màn hình ngay!")
        }
    }

    func triggerSingleCardSequenceTest() {
        Task {
            let granted = await notifier.requestAuthorization()
            guard granted else {
                errorMessage = "Vui lòng bật quyền Thông báo cho BandNav trong Cài đặt iPhone."
                return
            }
            notifier.scheduleSingleCardSequenceTest(settings: settings)
            showToast("Khóa màn hình ngay! Band sẽ nhận chuỗi 250m → 120m → 50m (3s/nhịp)")
        }
    }

    func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    func copyTelemetryLogToClipboard() {
        let text = telemetryLog.isEmpty ? "Chưa có nhật ký hành trình." : telemetryLog.joined(separator: "\n")
        UIPasteboard.general.string = text
        showToast("Đã copy \(telemetryLog.count) dòng nhật ký Viterbi")
    }

    func clearTelemetryLog() {
        telemetryLog.removeAll()
    }

    // MARK: - Internal Engine Wiring

    private func wireCallbacks() {
        locationService.onLocationUpdate = { [weak self] location in
            guard let self, !self.isSimulating4x else { return }
            let coord = Coordinate(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
            self.feedEngine(
                coordinate: coord,
                speedMps: location.speed,
                courseDegrees: location.course,
                accuracy: location.horizontalAccuracy,
                timestamp: location.timestamp
            )
        }

        simulator.onSimulatedFix = { [weak self] coord, speedMps, bearing, accuracy, date in
            guard let self, self.isSimulating4x else { return }
            self.feedEngine(
                coordinate: coord,
                speedMps: speedMps,
                courseDegrees: bearing,
                accuracy: accuracy,
                timestamp: date
            )
        }

        simulator.onTunnelGPSLossTriggered = { [weak self] in
            guard let self, let engine = self.engine, let route = self.activeRoute else { return }
            if let event = engine.simulateTunnelGPSLoss(now: Date()) {
                self.recordTelemetry("TUNNEL → GPS-LOST")
                self.handleEngineEvent(event, route: route)
            }
        }

        simulator.onFinished = { [weak self] in
            guard let self, let route = self.activeRoute else { return }
            self.liveCoordinate = route.destinationCoordinate
            if self.engine?.hasArrived == false && self.arrivalSummary == nil {
                let arrivedPayload = BandNotificationFormatter.format(
                    event: .arrived(destinationName: route.destinationName, onRoad: route.steps.last?.roadName),
                    settings: self.settings
                )
                self.deliverToBandAndVoice(arrivedPayload, eventLabel: "TỚI NƠI", isStraightHeartbeat: false)
            }
            self.completeNavigationWithArrival(route: route, wasIdleAutoStop: false)
        }

        remoteControl.onNextPressed = { [weak self] in
            self?.resendCurrentAlertToBand()
        }
        remoteControl.onPreviousPressed = { [weak self] in
            self?.triggerManualReroute()
        }
        remoteControl.onPlayPausePressed = { [weak self] in
            guard let self else { return }
            self.settings.voiceMode = (self.settings.voiceMode == .off) ? .headphonesOnly : .off
            let msg = self.settings.voiceMode == .off ? "Đã tắt giọng nói" : "Đã bật giọng nói tai nghe"
            let feedback = BandAlertPayload(title: "🎧 GIỌNG NÓI", body: msg, speechText: msg)
            self.notifier.send(feedback, replacePrevious: false)
        }
    }

    private func feedEngine(
        coordinate: Coordinate,
        speedMps: Double,
        courseDegrees: Double,
        accuracy: Double,
        timestamp: Date
    ) {
        guard let engine, let route = activeRoute else { return }
        let tick = engine.processLocation(
            coordinate,
            speedMetersPerSecond: speedMps,
            courseDegrees: courseDegrees,
            horizontalAccuracy: accuracy,
            timestamp: timestamp
        )
        activeSnapshot = tick.snapshot
        // Road-snapped coordinate glides smoothly on the blue centerline just like Google Maps!
        liveCoordinate = tick.snapshot.snappedCoordinate ?? coordinate

        // Road-locked 3D camera heading prevents red-light compass spinning and glides around corners
        if let roadBearing = tick.snapshot.matchedRoadBearing {
            liveHeading = blendHeading(current: liveHeading, target: roadBearing, alpha: speedMps < 2.0 ? 0.45 : 0.65)
        } else if courseDegrees >= 0 && speedMps >= 1.8 {
            liveHeading = blendHeading(current: liveHeading, target: courseDegrees, alpha: 0.6)
        }

        // Update Lock Screen info periodically if Remote Control is enabled
        if remoteControl.isActive && timestamp.timeIntervalSince(lastLockScreenUpdateDate) >= 2.0 {
            lastLockScreenUpdateDate = timestamp
            let preview = BandNotificationFormatter.formatOnDemand(snapshot: tick.snapshot, settings: settings)
            remoteControl.updateLockScreenInfo(
                title: preview.title,
                subtitle: tick.snapshot.toRoadName ?? route.destinationName
            )
        }

        for event in tick.events {
            recordTelemetry(formatTelemetryLine(snapshot: tick.snapshot, course: courseDegrees, event: event))
            handleEngineEvent(event, route: route)
        }

        if tick.events.isEmpty && timestamp.timeIntervalSince(lastTelemetryLogDate) >= 2.0 {
            lastTelemetryLogDate = timestamp
            recordTelemetry(formatTelemetryLine(snapshot: tick.snapshot, course: courseDegrees, event: nil))
        }
    }

    private func recordTelemetry(_ line: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let stamped = "[\(formatter.string(from: Date()))] \(line)"
        telemetryLog.append(stamped)
        if telemetryLog.count > 60 {
            telemetryLog.removeFirst(telemetryLog.count - 60)
        }
    }

    private func formatTelemetryLine(snapshot: NavigationSnapshot, course: Double, event: NavigationEvent?) -> String {
        let stepTag = "S#\(snapshot.currentStepIndex + 1)/\(max(1, snapshot.totalSteps))"
        let dist = Int(snapshot.distanceToTurnMeters.rounded())
        let speed = Int(snapshot.speedKmh.rounded())
        let courseStr = course >= 0 ? "\(Int(course.rounded()))°" : "-"
        let roadStr = snapshot.matchedRoadBearing.map { "\(Int($0.rounded()))°" } ?? "-"
        let offTag = snapshot.isOffRoute ? " OFF" : ""
        let eventTag: String
        if let event {
            switch event {
            case .started: eventTag = " → STARTED"
            case .postTurnConfirmed: eventTag = " → POST-TURN"
            case .prepare: eventTag = " → PREPARE"
            case .countdownUpdate: eventTag = " → COUNTDOWN"
            case .imminent: eventTag = " → IMMINENT"
            case .straightHeartbeat: eventTag = " → STRAIGHT"
            case .rerouteRequested: eventTag = " → REROUTE"
            case .gpsLost: eventTag = " → GPS-LOST"
            case .arrived: eventTag = " → ARRIVED"
            case .idleAutoStopped: eventTag = " → IDLE-STOP"
            }
        } else {
            eventTag = ""
        }
        return "\(stepTag) d=\(dist)m v=\(speed) c=\(courseStr)/r=\(roadStr)\(offTag)\(eventTag)"
    }

    private func blendHeading(current: Double, target: Double, alpha: Double) -> Double {
        let delta = Coordinate.turnDelta(from: current, to: target)
        return (current + delta * alpha + 360.0).truncatingRemainder(dividingBy: 360.0)
    }

    private func handleEngineEvent(_ event: NavigationEvent, route: NavigationRoute) {
        let payload = BandNotificationFormatter.format(event: event, settings: settings)
        let (eventLabel, isStraightHeartbeat, isPostTurnConfirm): (String, Bool, Bool) = {
            switch event {
            case .started: return ("BẮT ĐẦU", false, false)
            case .postTurnConfirmed: return ("SAU CUA", false, true)
            case .prepare: return ("CHUẨN BỊ", false, false)
            case .countdownUpdate: return ("ĐẾM NGƯỢC", false, false)
            case .imminent: return ("SÁT CUA", false, false)
            case .straightHeartbeat: return ("ĐƯỜNG THẲNG", true, false)
            case .rerouteRequested: return ("LỆCH ĐƯỜNG", false, false)
            case .gpsLost: return ("MẤT GPS", false, false)
            case .arrived: return ("TỚI NƠI", false, false)
            case .idleAutoStopped: return ("TỰ DỪNG", false, false)
            }
        }()

        if case .arrived = event {
            liveCoordinate = route.destinationCoordinate
        }
        deliverToBandAndVoice(
            payload,
            eventLabel: eventLabel,
            isStraightHeartbeat: isStraightHeartbeat,
            isPostTurnConfirm: isPostTurnConfirm
        )

        switch event {
        case .rerouteRequested(let fromCoord):
            performReroute(
                from: fromCoord,
                destinationName: route.destinationName,
                destinationAddress: route.destinationAddress,
                destinationCoord: route.destinationCoordinate
            )
        case .arrived:
            completeNavigationWithArrival(route: route, wasIdleAutoStop: false)
        case .idleAutoStopped:
            completeNavigationWithArrival(route: route, wasIdleAutoStop: true)
        default:
            break
        }
    }

    private func performReroute(
        from origin: Coordinate,
        destinationName: String,
        destinationAddress: String?,
        destinationCoord: Coordinate
    ) {
        guard !isRerouting else { return }
        isRerouting = true

        Task {
            do {
                let dest = ResolvedDestination(
                    name: destinationName,
                    address: destinationAddress ?? "",
                    coordinate: destinationCoord
                )
                let outcome = try await routingService.computeRoutes(from: origin, to: dest, settings: settings)
                googleQuota = store.loadGoogleQuota()
                if let newRoute = outcome.routes.first {
                    activeRoute = newRoute
                    engine?.updateRoute(newRoute, now: Date())
                    if isSimulating4x {
                        simulator.switchToReroutedRoute(newRoute)
                    }
                    let snap = engine?.startSnapshot()
                    activeSnapshot = snap
                    if let snap {
                        let updatedPayload = BandNotificationFormatter.format(event: .started(snap), settings: settings)
                        deliverToBandAndVoice(updatedPayload, eventLabel: "TUYẾN MỚI", isStraightHeartbeat: false)
                    }
                }
            } catch {
                let errPayload = BandNotificationFormatter.formatRerouteNetworkError()
                deliverToBandAndVoice(errPayload, eventLabel: "LỖI MẠNG", isStraightHeartbeat: false)
            }
            isRerouting = false
        }
    }

    private func deliverToBandAndVoice(
        _ payload: BandAlertPayload,
        eventLabel: String = "THẺ BAND",
        isStraightHeartbeat: Bool = false,
        isPostTurnConfirm: Bool = false
    ) {
        let now = Date()
        let delta = bandAlertHistory.last.map { now.timeIntervalSince($0.timestamp) }
        let record = BandAlertRecord(
            timestamp: now,
            eventLabel: eventLabel,
            title: payload.title,
            body: payload.body,
            doublePulse: payload.doublePulse,
            replacedPrevious: settings.singleCardOnBand,
            deltaSeconds: delta
        )
        bandAlertHistory.append(record)
        if bandAlertHistory.count > 80 {
            bandAlertHistory.removeFirst(bandAlertHistory.count - 80)
        }

        lastBandPayload = payload
        bandPulseTick += 1
        if isSimulating4x {
            simulator.notifyBandAlertDelivered(
                doublePulse: payload.doublePulse,
                isStraightHeartbeat: isStraightHeartbeat,
                isPostTurnConfirm: isPostTurnConfirm
            )
        }
        notifier.send(payload, replacePrevious: settings.singleCardOnBand)
        voiceCoach.speak(
            payload.speechText,
            mode: settings.voiceMode,
            remoteControlActive: remoteControl.isActive
        )
    }

    private func startGPSWatchdog() {
        stopGPSWatchdog()
        gpsWatchdogTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let engine = self.engine, let route = self.activeRoute else { return }
                if let event = engine.checkGPSWatchdog(now: Date()) {
                    self.handleEngineEvent(event, route: route)
                }
            }
        }
    }

    private func stopGPSWatchdog() {
        gpsWatchdogTimer?.invalidate()
        gpsWatchdogTimer = nil
    }

    private func showToast(_ text: String) {
        toastMessage = text
        Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if self.toastMessage == text {
                self.toastMessage = nil
            }
        }
    }
}
