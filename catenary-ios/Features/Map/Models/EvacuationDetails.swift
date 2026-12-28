import Foundation
import CoreFoundation

/// The layer IDs and property schemas match catenary-web's evacuationDetails.ts.
/// Only rendered text labels are selectable; polygon fills are never hit-tested.
enum EvacuationSource: String, CaseIterable, Hashable {
    case statewide = "evacuation_ca_fire"
    case combined = "ca_evacuations_fire_evac"
    case losAngeles = "los_angeles_city_fire_evac"
    case manual = "fire_evac_manual"

    var labelLayerID: String { rawValue + "_txt" }
    var boundsLayerID: String { rawValue + "_bounds" }

    static let hitTestOrder: [Self] = [.manual, .losAngeles, .combined, .statewide]

    var name: String {
        switch self {
        case .statewide: return "California statewide evacuations (CA_EVACUATIONS_PROD)"
        case .combined: return "California combined statewide evacuation feed"
        case .losAngeles: return "City of Los Angeles evacuation areas"
        case .manual: return "Catenary manually maintained evacuation areas"
        }
    }

    var feedURL: URL {
        let path: String
        switch self {
        case .statewide: path = "data/evac_california.json"
        case .combined: path = "data/ca_evacuations.json"
        case .losAngeles: path = "data/los_angeles_evac.json"
        case .manual: path = "manual_data/evac.json"
        }
        return URL(string: "https://fireboundscache.catenarymaps.org/" + path)!
    }

    var statusKey: String {
        switch self {
        case .statewide: return "STATUS"
        case .combined: return "zone_status"
        case .losAngeles: return "Label"
        case .manual: return "status"
        }
    }

    var orderValues: [String] {
        switch self {
        case .statewide, .combined: return ["Evacuation Order"]
        case .losAngeles: return ["Mandatory", "Evacuation Order"]
        case .manual: return ["go"]
        }
    }

    var warningValues: [String] {
        switch self {
        case .statewide, .combined, .losAngeles: return ["Evacuation Warning", "Warning", "Advisory"]
        case .manual: return ["set"]
        }
    }
    var liftedValues: [String] { ["Evacuation/Advisory Lifted"] }

    func normalizedStatus(_ raw: String?) -> String? {
        guard let raw else { return nil }
        switch (self, raw) {
        case (.losAngeles, "Mandatory"), (.manual, "go"): return "Evacuation Order"
        case (.losAngeles, "Warning"), (.manual, "set"): return "Evacuation Warning"
        default: return raw
        }
    }
}

struct EvacuationDetails: Hashable {
    enum Tone: Hashable { case order, warning, advisory, lifted, neutral }
    struct Field: Hashable {
        let label: String
        let value: String
    }

    let source: EvacuationSource
    let status: String
    let tone: Tone
    let fields: [Field]
    let officialURL: URL?
    let featureID: String?

    var identity: String {
        let fallback = fields.map { $0.label + "=" + $0.value }.joined(separator: "|")
        return source.rawValue + "|" + (featureID ?? fallback) + "|" + status
    }

    static func from(source: EvacuationSource, properties: [String: Any],
                     featureIdentifier: Any? = nil) -> Self {
        var fields: [Field] = []
        func text(_ key: String) -> String? { scalar(properties[key]) }
        func add(_ label: String, _ key: String) {
            if let value = text(key) { fields.append(Field(label: label, value: value)) }
        }
        func time(_ label: String, _ key: String) {
            if let value = timestamp(text(key)) { fields.append(Field(label: label, value: value)) }
        }

        let status = source.normalizedStatus(text(source.statusKey)) ?? "Evacuation status unavailable"
        let tone: Tone
        switch status {
        case "Evacuation Order": tone = .order
        case "Evacuation Warning", "Warning": tone = .warning
        case "Advisory": tone = .advisory
        case "Evacuation/Advisory Lifted": tone = .lifted
        default: tone = .neutral
        }

        switch source {
        case .statewide:
            add("Zone", "ZONE_NAME")
            add("Zone ID", "ZONE_ID")
            add("County", "COUNTY")
            add("City", "CITY")
            add("Event type", "EVENT_TYPE")
            add("Critical information", "CRITICAL_INFO")
            add("Public information", "PUBLIC_INFO")
            add("Notes", "NOTES")
            time("Zone last edited", "EDIT_DATE")
            time("Statewide last updated", "STATEWIDE_LAST_UPDATED")
        case .combined:
            add("Zone ID", "zone_id")
            add("Area", "known_as")
            add("Community", "community")
            add("County", "county_name")
            add("City code", "city_abbr")
            add("Reason", "zone_status_reason")
            add("Location description", "location_description")
            add("North of", "north_of")
            add("East of", "east_of")
            add("South of", "south_of")
            add("West of", "west_of")
            time("Last updated", "last_updated")
            add("Data provider", "data_source_name")
        case .losAngeles:
            // The documented LA feed contains only Label; do not invent a zone or agency.
            break
        case .manual:
            add("Area", "name")
            add("Notes", "notes")
        }

        let url = safeHTTPS(text("original_source_url")) ?? safeHTTPS(text("url"))
        let identifier = text("GlobalID") ?? text("ZONE_ID") ?? text("zone_id")
            ?? text("OBJECTID") ?? scalar(featureIdentifier)
        return Self(source: source, status: status, tone: tone, fields: fields,
                    officialURL: url, featureID: identifier)
    }

    private static func scalar(_ value: Any?) -> String? {
        if let value = value as? String {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
           number.doubleValue.isFinite {
            return number.stringValue
        }
        return nil
    }

    private static func timestamp(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let date: Date
        if raw.count == 13, raw.allSatisfy({ $0.isASCII && $0.isNumber }), let milliseconds = Int64(raw) {
            date = Date(timeIntervalSince1970: Double(milliseconds) / 1000)
        } else {
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            guard let parsed = fractional.date(from: raw) ?? ISO8601DateFormatter().date(from: raw)
            else { return nil }
            date = parsed
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss 'UTC'"
        return formatter.string(from: date)
    }

    private static func safeHTTPS(_ value: String?) -> URL? {
        guard let value, let parts = URLComponents(string: value),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, let url = parts.url else { return nil }
        return url
    }
}
