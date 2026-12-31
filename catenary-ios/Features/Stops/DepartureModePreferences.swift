import Foundation

/// Only explicit user selections are persisted; data-dependent fallbacks are derived.
enum DepartureModePreferences {
    static let stationKey = "stationDeparturePreferredMode"
    static let nearbyKey = "nearbyDepartureSelectedModes"

    static func stationMode<Mode: RawRepresentable & Equatable>(
        preferred: String, available: [Mode]
    ) -> Mode? where Mode.RawValue == String {
        if let mode = Mode(rawValue: preferred), available.contains(mode) {
            return mode
        }
        return available.first
    }

    /// An empty preference (including an older, entirely unrecognized value) means all modes.
    static func nearbySelection<Mode: RawRepresentable & Hashable>(
        stored: String, allModes: [Mode]
    ) -> Set<Mode> where Mode.RawValue == String {
        let known = Set(allModes)
        let selected = Set(stored.split(separator: ",").compactMap { Mode(rawValue: String($0)) })
            .intersection(known)
        return selected.isEmpty ? known : selected
    }

    static func encodeNearbySelection<Mode: RawRepresentable & Hashable>(
        _ selection: Set<Mode>, allModes: [Mode]
    ) -> String where Mode.RawValue == String {
        let known = Set(allModes)
        let selected = selection.intersection(known)
        if selected.isEmpty || selected == known { return "" }
        return selected.map(\.rawValue).sorted().joined(separator: ",")
    }

    /// When a saved filter is active, every mode and the reset action must remain reachable,
    /// even if the current location temporarily has no matching departures.
    static func nearbyPickerModes<Mode: Hashable>(
        available: [Mode], selected: Set<Mode>, allModes: [Mode]
    ) -> [Mode] {
        if selected != Set(allModes) { return allModes }
        return available.count > 1 ? available : []
    }
}
