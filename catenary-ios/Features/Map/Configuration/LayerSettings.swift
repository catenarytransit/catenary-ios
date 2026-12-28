//
//  LayerSettings.swift
//  catenary-ios
//

import Foundation

struct AllLayerSettings: Codable, Equatable {
    var bus: LayerCategorySettings = LayerCategorySettings()
    /// Coach is off until the user opts in, including its vehicles, routes and stops.
    var coach: LayerCategorySettings = LayerCategorySettings.coachDefault
    var localrail: LayerCategorySettings = LayerCategorySettings()
    var intercityrail: LayerCategorySettings = LayerCategorySettings(labelrealtimedots: LabelSettings(trip: true))
    var other: LayerCategorySettings = LayerCategorySettings()
    var more: MoreSettings = MoreSettings()

    init() {}

    private enum CodingKeys: String, CodingKey {
        case bus, coach, localrail, intercityrail, other, more
    }

    /// Settings saved before the coach layer existed have no `coach` key. Keep the
    /// user's other choices instead of discarding everything and starting over.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        bus = try container.decodeIfPresent(LayerCategorySettings.self, forKey: .bus) ?? bus
        coach = try container.decodeIfPresent(LayerCategorySettings.self, forKey: .coach) ?? coach
        localrail = try container.decodeIfPresent(LayerCategorySettings.self, forKey: .localrail) ?? localrail
        intercityrail = try container.decodeIfPresent(LayerCategorySettings.self, forKey: .intercityrail) ?? intercityrail
        other = try container.decodeIfPresent(LayerCategorySettings.self, forKey: .other) ?? other
        more = try container.decodeIfPresent(MoreSettings.self, forKey: .more) ?? more
    }

    subscript(index: Int) -> LayerCategorySettings? {
        switch index {
        case 1: return intercityrail
        case 2: return localrail
        case 3: return bus
        case 4: return other
        case 5: return coach
        default: return nil
        }
    }

    subscript(name: String) -> LayerCategorySettings? {
        switch name {
        case "Rail": return intercityrail
        case "Metro/Tram": return localrail
        case "Bus": return bus
        case "Coach": return coach
        case "Other": return other
        default: return nil
        }
    }
}

struct LayerCategorySettings: Codable, Equatable {
    var visiblerealtimedots: Bool = true
    var labeltrajectories: Bool = false
    var labelshapes: Bool = true
    var stops: Bool = true
    var shapes: Bool = true
    var labelstops: Bool = true
    var labelrealtimedots: LabelSettings = LabelSettings()
    var routesMinZoom: Double? = nil

    var routeLabelsVisible: Bool { shapes && labelshapes }
    var stopLabelsVisible: Bool { stops && labelstops }

    static func minimumRoutesZoom(_ category: String) -> Double { category == "bus" ? 8 : 3 }
    static func defaultRoutesZoom(_ category: String) -> Double {
        switch category {
        case "bus": return 11
        case "coach": return 6
        case "localrail": return 5
        default: return 3
        }
    }
    func effectiveRoutesMinZoom(_ category: String) -> Double {
        let value = routesMinZoom.flatMap { $0.isFinite ? $0 : nil } ?? Self.defaultRoutesZoom(category)
        return (min(16, max(Self.minimumRoutesZoom(category), value)) * 2).rounded() / 2
    }
    var effectiveBusLabelsMinZoom: Double { max(13, effectiveRoutesMinZoom("bus")) }

    /// Everything is off until opted in: live vehicles, routes, stops and their labels.
    static let coachDefault = LayerCategorySettings(
        visiblerealtimedots: false,
        labelshapes: false,
        stops: false,
        shapes: false,
        labelstops: false
    )
}

struct LabelSettings: Codable, Equatable {
    var route: Bool = true
    var trip: Bool = false
    var vehicle: Bool = false
    var headsign: Bool = false
    var direction: Bool = false
    var speed: Bool = false
    var occupancy: Bool = true
    var delay: Bool = true
}

struct MoreSettings: Codable, Equatable {
    var foamermode: FoamermodeSettings = FoamermodeSettings()
    var showstationentrances: Bool = true
    var showstationart: Bool = false
    var showbikelanes: Bool = false
    var showcoords: Bool = false
}

struct FoamermodeSettings: Codable, Equatable {
    var infra: Bool = false
    var maxspeed: Bool = false
    var signalling: Bool = false
    var electrification: Bool = false
    var gauge: Bool = false
    var dummy: Bool = true
}

enum LayerSettingsPersistence {
    private static let defaultsKey = "allLayerSettings.v1"

    static func load(from defaults: UserDefaults = .standard) -> AllLayerSettings {
        guard let data = defaults.data(forKey: defaultsKey),
              let settings = try? JSONDecoder().decode(AllLayerSettings.self, from: data) else {
            return AllLayerSettings()
        }
        return settings
    }

    static func save(_ settings: AllLayerSettings, to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: defaultsKey)
    }
}
