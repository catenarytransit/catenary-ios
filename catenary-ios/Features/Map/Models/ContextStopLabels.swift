import Foundation

/// The optional connection metadata already supplied by Birch route_info and
/// Ramonda's initial trip message. Keep it optional so older feeds and payloads
/// lacking connection details can still show a spaced selection of stops.
struct ContextStopConnections: Codable, Equatable, Sendable {
    struct ConnectingRoute: Codable, Equatable, Sendable {
        let routeType: Int?

        enum CodingKeys: String, CodingKey {
            case routeType = "route_type"
        }
    }

    private struct RouteIdentity: Hashable {
        let chateauID: String
        let routeID: String
    }

    let connectionsPerStop: [String: [String: [String]]]
    let connectingRoutes: [String: [String: ConnectingRoute]]

    enum CodingKeys: String, CodingKey {
        case connectionsPerStop = "connections_per_stop"
        case connectingRoutes = "connecting_routes"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Malformed optional connection data must not prevent loading a trip.
        connectionsPerStop = (try? container.decodeIfPresent(
            [String: [String: [String]]].self, forKey: .connectionsPerStop
        )) ?? [:]
        connectingRoutes = (try? container.decodeIfPresent(
            [String: [String: ConnectingRoute]].self, forKey: .connectingRoutes
        )) ?? [:]
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if !connectionsPerStop.isEmpty {
            try container.encode(connectionsPerStop, forKey: .connectionsPerStop)
        }
        if !connectingRoutes.isEmpty {
            try container.encode(connectingRoutes, forKey: .connectingRoutes)
        }
    }

    /// Count a connecting route only once even if both a station and its
    /// platform, or multiple entries, identify the same route.
    func score(stopIDs: [String], chateauID: String, routeID: String?) -> Int {
        var seen = Set<RouteIdentity>()
        var score = 0
        for stopID in stopIDs {
            for (chateau, routeIDs) in connectionsPerStop[stopID] ?? [:] {
                for id in routeIDs {
                    guard chateau != chateauID || id != routeID,
                          let route = connectingRoutes[chateau]?[id],
                          seen.insert(RouteIdentity(chateauID: chateau, routeID: id)).inserted else { continue }
                    switch route.routeType ?? -1 {
                    case 2, 100...199: score += 4
                    case 0, 1, 400...499, 900...999: score += 3
                    default: score += 1
                    }
                }
            }
        }
        return score
    }
}

struct ContextStopLabelCandidate {
    let latitude: Double
    let longitude: Double
    let connectionScore: Int
}

struct ContextStopLabelRank: Equatable {
    var minimumZoom: Int
    var sortKey: Int
    /// 0 = intermediate, 1 = first (including single-stop trips), 2 = last.
    let terminalRole: Int
}

enum ContextStopLabels {
    // Mirror catenary-web #445, including the lower coach minimum. Also
    // recognise the extended rail and local bus types used by the iOS client.
    static func zooms(routeType: Int?) -> (minimum: Int, full: Int) {
        switch routeType ?? -1 {
        case 3, 11, 700...799: return (10, 13)
        case 200...209: return (7, 13)
        case 2, 100...199: return (3, 10)
        default: return (7, 11)
        }
    }

    /// Greedy, progressive selection in cumulative zoom-0 Mercator pixels.
    /// Spacing is measured along the ordered stops, so a dense urban cluster
    /// cannot use the entire label budget of a route continuing into rural areas.
    static func rank(_ stops: [ContextStopLabelCandidate], routeType: Int?) -> [ContextStopLabelRank] {
        guard !stops.isEmpty else { return [] }
        let (minimum, full) = zooms(routeType: routeType)
        var result = stops.indices.map { index in
            let role = index == 0 ? 1 : (index == stops.count - 1 ? 2 : 0)
            return ContextStopLabelRank(minimumZoom: role == 0 ? full : minimum,
                                        sortKey: role == 0 ? index + stops.count : 0,
                                        terminalRole: role)
        }

        let positions = routePositions(stops)
        var selected = [positions[0], positions[positions.count - 1]]
        let candidates = stops.indices.filter { result[$0].terminalRole == 0 }.sorted {
            if stops[$0].connectionScore != stops[$1].connectionScore {
                return stops[$0].connectionScore > stops[$1].connectionScore
            }
            return $0 < $1
        }
        var rank = 1
        for zoom in minimum..<full {
            let gap = 112.0 / pow(2.0, Double(zoom))
            for index in candidates where result[index].minimumZoom == full {
                let position = positions[index]
                let insertion = lowerBound(selected, position)
                if insertion > 0 && position - selected[insertion - 1] < gap { continue }
                if insertion < selected.count && selected[insertion] - position < gap { continue }
                selected.insert(position, at: insertion)
                result[index].minimumZoom = zoom
                result[index].sortKey = rank
                rank += 1
            }
        }
        // At full detail all stops are eligible; keep transfer hubs first
        // when MapLibre has to resolve remaining screen-space collisions.
        for index in candidates where result[index].minimumZoom == full {
            result[index].sortKey = rank
            rank += 1
        }
        return result
    }

    private static func routePositions(_ stops: [ContextStopLabelCandidate]) -> [Double] {
        var previous: (x: Double, y: Double)?
        var distance = 0.0
        return stops.map { stop in
            guard stop.latitude.isFinite, stop.longitude.isFinite else { return distance }
            let latitude = min(85.051129, max(-85.051129, stop.latitude)) * .pi / 180
            let x = (((stop.longitude / 360).truncatingRemainder(dividingBy: 1) + 1)
                .truncatingRemainder(dividingBy: 1)) * 512
            let y = (0.5 - asinh(tan(latitude)) / (2 * .pi)) * 512
            if let previous {
                let dx = abs(x - previous.x)
                distance += hypot(min(dx, 512 - dx), y - previous.y)
            }
            previous = (x, y)
            return distance
        }
    }

    private static func lowerBound(_ sorted: [Double], _ value: Double) -> Int {
        var lo = 0
        var hi = sorted.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if sorted[mid] < value { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }
}
