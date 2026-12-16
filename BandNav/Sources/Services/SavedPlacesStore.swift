import Foundation
import Security

/// Lightweight Keychain helper for securely storing the user's Google Routes API key.
final class KeychainStore {
    static let shared = KeychainStore()
    private let service = "com.bandnav.keychain"
    private let googleApiKeyAccount = "google_routes_api_key"

    private init() {}

    var googleAPIKey: String {
        get { read(account: googleApiKeyAccount) ?? "" }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                delete(account: googleApiKeyAccount)
            } else {
                save(trimmed, account: googleApiKeyAccount)
            }
        }
    }

    private func save(_ value: String, account: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var newItem = query
            newItem[kSecValueData as String] = data
            newItem[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(newItem as CFDictionary, nil)
        }
    }

    private func read(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// Persists settings, saved places, 5 recent destinations, and Google monthly quota counter.
final class SavedPlacesStore {
    static let shared = SavedPlacesStore()

    private let defaults = UserDefaults.standard
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    private enum Keys {
        static let settings = "bandnav.settings.v1"
        static let savedPlaces = "bandnav.saved_places.v1"
        static let recents = "bandnav.recent_destinations.v1"
        static let googleQuota = "bandnav.google_quota.v1"
    }

    private init() {}

    func loadSettings() -> NavSettings {
        guard let data = defaults.data(forKey: Keys.settings),
              let decoded = try? decoder.decode(NavSettings.self, from: data) else {
            return NavSettings()
        }
        return decoded
    }

    func saveSettings(_ settings: NavSettings) {
        if let data = try? encoder.encode(settings) {
            defaults.set(data, forKey: Keys.settings)
        }
    }

    func loadSavedPlaces() -> [SavedPlace] {
        guard let data = defaults.data(forKey: Keys.savedPlaces),
              let decoded = try? decoder.decode([SavedPlace].self, from: data) else {
            return []
        }
        return decoded
    }

    func saveSavedPlaces(_ places: [SavedPlace]) {
        if let data = try? encoder.encode(places) {
            defaults.set(data, forKey: Keys.savedPlaces)
        }
    }

    func loadRecents() -> [RecentDestination] {
        guard let data = defaults.data(forKey: Keys.recents),
              let decoded = try? decoder.decode([RecentDestination].self, from: data) else {
            return []
        }
        return decoded
    }

    func recordRecent(name: String, address: String, coordinate: Coordinate) -> [RecentDestination] {
        var list = loadRecents()
        list.removeAll { existing in
            existing.coordinate.distance(to: coordinate) < 35.0 ||
            existing.name.caseInsensitiveCompare(name) == .orderedSame
        }
        let item = RecentDestination(name: name, address: address, coordinate: coordinate, visitedAt: Date())
        list.insert(item, at: 0)
        if list.count > 5 {
            list = Array(list.prefix(5))
        }
        if let data = try? encoder.encode(list) {
            defaults.set(data, forKey: Keys.recents)
        }
        return list
    }

    func clearRecents() {
        defaults.removeObject(forKey: Keys.recents)
    }

    func loadGoogleQuota() -> GoogleQuotaTracker {
        guard let data = defaults.data(forKey: Keys.googleQuota),
              var decoded = try? decoder.decode(GoogleQuotaTracker.self, from: data) else {
            return GoogleQuotaTracker()
        }
        decoded.resetIfNeeded()
        return decoded
    }

    func saveGoogleQuota(_ tracker: GoogleQuotaTracker) {
        if let data = try? encoder.encode(tracker) {
            defaults.set(data, forKey: Keys.googleQuota)
        }
    }
}
