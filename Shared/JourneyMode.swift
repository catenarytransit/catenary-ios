import SwiftUI

/// Transport mode as shown to the rider. Bus, trolleybus, metro, tram and train use the SBB-style custom
/// symbols in `Shared.xcassets`; the rest fall back to SF Symbols.
enum JourneyMode: String, Codable, Hashable, CaseIterable {
    case bus, trolleyBus, metro, tram, train, ferry, walk, bike, other

    /// Custom symbol name in `Shared.xcassets`, when there is one.
    var customSymbol: String? {
        switch self {
        case .bus: return "mode.bus"
        case .trolleyBus: return "mode.trolleybus"
        case .metro: return "mode.metro"
        case .tram: return "mode.tram"
        case .train: return "mode.train"
        case .ferry, .walk, .bike, .other: return nil
        }
    }

    var systemSymbol: String {
        switch self {
        case .bus, .trolleyBus: return "bus.fill"
        case .metro, .tram, .train, .other: return "tram.fill"
        case .ferry: return "ferry.fill"
        case .walk: return "figure.walk"
        case .bike: return "bicycle"
        }
    }

    /// Size it with `.font`, like any SF Symbol.
    var image: Image {
        if let customSymbol { return Image(customSymbol) }
        return Image(systemName: systemSymbol)
    }

    /// Matches the Android app's LegModeIcon/legModeLabel category rules, including the GTFS routeType fallback.
    init(mode: String, routeType: Int?) {
        let upper = mode.uppercased()
        if ["TROLLEYBUS", "TROLLEY_BUS"].contains(upper) || routeType == 11 { self = .trolleyBus }
        else if ["BUS", "COACH"].contains(upper) || routeType == 3 { self = .bus }
        else if ["SUBWAY", "METRO"].contains(upper) || routeType == 1 { self = .metro }
        else if ["TRAM", "LIGHT_RAIL"].contains(upper) || routeType == 0 { self = .tram }
        else if ["RAIL", "TRAIN", "REGIONAL_RAIL", "HIGH_SPEED_RAIL"].contains(upper) || routeType == 2 { self = .train }
        else if upper == "FERRY" || routeType == 4 { self = .ferry }
        else if upper == "WALK" { self = .walk }
        else if ["BIKE", "BICYCLE"].contains(upper) { self = .bike }
        else { self = .other }
    }
}
