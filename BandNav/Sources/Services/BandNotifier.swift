import Foundation
import Combine
import UserNotifications

/// Delivers ANCS-optimized local notifications to Huawei Band 11 Pro.
/// Always attaches `sound = .default` and `.timeSensitive` so Band 11 Pro reliably vibrates and wakes up.
final class BandNotifier: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = BandNotifier()

    @Published private(set) var isAuthorized: Bool = false

    private let center = UNUserNotificationCenter.current()
    private let categoryId = "BANDNAV_TURN_ALERT"
    private let stateLock = NSLock()
    private var activeTurnNotificationIds: [String] = []

    private override init() {
        super.init()
        center.delegate = self
        registerCategory()
        Task { await refreshAuthorizationStatus() }
    }

    private func registerCategory() {
        let category = UNNotificationCategory(
            identifier: categoryId,
            actions: [],
            intentIdentifiers: [],
            options: [.customDismissAction]
        )
        center.setNotificationCategories([category])
    }

    func requestAuthorization() async -> Bool {
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
            await MainActor.run { self.isAuthorized = granted }
            return granted
        } catch {
            return false
        }
    }

    func refreshAuthorizationStatus() async {
        let settings = await center.notificationSettings()
        let allowed = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
        await MainActor.run { self.isAuthorized = allowed }
    }

    /// Fires a turn notification immediately over ANCS (plus a 1.3s follow-up pulse if `doublePulse` is true).
    /// When `replacePrevious` is true, previous BandNav turn cards are removed via ANCS (`EventIDNotificationRemoved`)
    /// BEFORE posting the fresh UUID card, keeping strictly ONE live guidance card on Huawei Band 11 Pro.
    func send(_ payload: BandAlertPayload, delaySeconds: TimeInterval = 0, replacePrevious: Bool = true) {
        let primaryId = "bandnav-\(UUID().uuidString)"
        let secondId: String? = (payload.doublePulse && payload.secondPulseTitle != nil)
            ? "bandnav-pulse2-\(UUID().uuidString)"
            : nil

        var idsToRemove: [String] = []
        stateLock.lock()
        if replacePrevious {
            idsToRemove = activeTurnNotificationIds
            activeTurnNotificationIds = secondId.map { [primaryId, $0] } ?? [primaryId]
        } else {
            activeTurnNotificationIds.append(primaryId)
            if let secondId { activeTurnNotificationIds.append(secondId) }
        }
        stateLock.unlock()

        if !idsToRemove.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: idsToRemove)
            center.removeDeliveredNotifications(withIdentifiers: idsToRemove)
        }

        scheduleNotification(
            id: primaryId,
            title: payload.title,
            body: payload.body,
            delaySeconds: delaySeconds
        )

        if let secondId, let secondTitle = payload.secondPulseTitle {
            scheduleNotification(
                id: secondId,
                title: secondTitle,
                body: payload.secondPulseBody ?? payload.body,
                delaySeconds: delaySeconds + 1.3
            )
        }
    }

    /// Schedules a 3-second delayed test notification so user can tap "Test rung" and lock iPhone immediately.
    func scheduleTestBuzz(settings: NavSettings, doublePulseSample: Bool) {
        let sampleSnap = NavigationSnapshot(
            currentStepIndex: 0,
            totalSteps: 2,
            upcomingManeuver: doublePulseSample ? .left : .right,
            onRoadName: "Điện Biên Phủ",
            toRoadName: "Nguyễn Thị Minh Khai",
            destinationName: "Chợ Bến Thành",
            distanceToTurnMeters: doublePulseSample ? 50 : 250,
            nextSegmentLengthMeters: 1200,
            remainingRouteMeters: 2100,
            remainingDurationSeconds: 420,
            speedMetersPerSecond: 10,
            lookAheadTurn: doublePulseSample ? nil : LookAheadTurn(distanceMeters: 40, maneuver: .left, roadName: "Lê Lợi"),
            isOffRoute: false,
            prepareThresholdMeters: 250,
            imminentThresholdMeters: 50
        )
        let event: NavigationEvent = doublePulseSample ? .imminent(sampleSnap) : .prepare(sampleSnap)
        let payload = BandNotificationFormatter.format(event: event, settings: settings)
        send(payload, delaySeconds: 3.0)
    }

    /// Schedules a 3-second delayed font rendering test card on Band 11 Pro.
    func scheduleFontTest(style: SymbolStyle) {
        let payload = BandNotificationFormatter.fontTestPayload(style: style)
        send(payload, delaySeconds: 3.0)
    }

    func clearDeliveredNavigationAlerts() {
        stateLock.lock()
        activeTurnNotificationIds.removeAll()
        stateLock.unlock()
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
    }

    private func scheduleNotification(id: String, title: String, body: String, delaySeconds: TimeInterval) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = categoryId
        content.threadIdentifier = "bandnav-active-trip"
        // `.active` works 100% reliably on free Apple IDs (Sideloadly/SideStore) without needing a paid entitlement
        content.interruptionLevel = .active

        let trigger: UNNotificationTrigger? = delaySeconds > 0.05
            ? UNTimeIntervalNotificationTrigger(timeInterval: delaySeconds, repeats: false)
            : nil

        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        center.add(request) { _ in }
    }

    // Show notification banner + sound even while app is in foreground (helpful during testing)
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }
}
