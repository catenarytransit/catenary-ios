import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct RailSegmentKey: Hashable, Codable {
    let onestop_feed_id: String
    let chateau: String
    let group_id: String
    let segment_id: String

    // Length-prefix fields so IDs containing punctuation cannot collide.
    var identity: String {
        [onestop_feed_id, chateau, group_id, segment_id]
            .map { "\($0.utf8.count):\($0)" }.joined()
    }
}

struct RouteClickLookup: Hashable {
    let segments: [RailSegmentKey]

    init(segments: [RailSegmentKey]) {
        self.segments = Array(Set(segments)).sorted { $0.identity < $1.identity }
    }

    var identity: String { segments.map(\.identity).joined() }

    var batches: [ArraySlice<RailSegmentKey>] {
        stride(from: 0, to: segments.count, by: 64).map { start in
            segments[start..<min(start + 64, segments.count)]
        }
    }
}

struct RailSegmentRoute: Decodable {
    let chateau: String
    let route_id: String
    let name: String?
    let color: String?

    var displayColor: String {
        let value = (color ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? "515152" : value.replacingOccurrences(of: "#", with: "")
    }

    var displayName: String {
        var label = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = " · " + route_id
        if label.hasSuffix(suffix) { label.removeLast(suffix.count) }
        label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return label.isEmpty || label == route_id ? "Rail" : label
    }
}

struct RenderedRouteHit: Equatable {
    let chateau: String
    let routeID: String
    let name: String
    let color: String
    let routeType: Int
}

struct RenderedRouteHits {
    let routes: [RenderedRouteHit]
    let lookup: RouteClickLookup?
}

enum RouteClickAPI {
    // Parse only features returned by the rendered-layer hit test.
    static func renderedRoutes(_ features: [[String: Any]]) -> RenderedRouteHits {
        var routes: [RenderedRouteHit] = []
        var seen = Set<[String]>()
        var pending: [RailSegmentKey] = []
        for attributes in features {
            func field(_ key: String) -> String? {
                if let value = attributes[key] as? String,
                   !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return value }
                if let value = attributes[key] as? NSNumber { return value.stringValue }
                return nil
            }
            guard let chateau = field("chateau") ?? field("chateau_id"),
                  let rawType = field("route_type"), let number = Double(rawType),
                  let type = Int(exactly: number) else { continue }
            let isCorridor = type == 2 && field("geometry_type") == "segment"
            let ids = field("route_id").map { [$0] } ?? routeIDs(attributes["routes"])
            if ids.isEmpty {
                guard isCorridor, field("scope") == "operator_map",
                      let feed = field("onestop_feed_id"),
                      let group = attributes["group_id"] as? String,
                      let segment = field("segment_id"),
                      segment.utf8.count == 64,
                      segment.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) })
                else { continue }
                pending.append(RailSegmentKey(onestop_feed_id: feed, chateau: chateau,
                                              group_id: group, segment_id: segment))
                continue
            }
            let label = field("route_label") ?? field("short_name") ?? field("long_name")
            let color = field("color") ?? field("colour")
            for id in ids where seen.insert([chateau, id]).inserted {
                let row = RailSegmentRoute(chateau: chateau, route_id: id, name: label, color: color)
                routes.append(RenderedRouteHit(chateau: chateau, routeID: id,
                                               name: isCorridor ? row.displayName : (label ?? id),
                                               color: row.displayColor, routeType: type))
            }
        }
        return RenderedRouteHits(routes: routes, lookup: pending.isEmpty ? nil : RouteClickLookup(segments: pending))
    }

    private static func nonBlank(_ id: String) -> Bool {
        !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // PostGIS shape tiles use PostgreSQL text arrays, while rail tiles use JSON.
    static func routeIDs(_ value: Any?) -> [String] {
        if let ids = value as? [String] { return ids.filter(nonBlank) }
        guard let raw = value as? String else { return [] }
        if raw.first == "[" {
            let ids = try? JSONDecoder().decode([String?].self, from: Data(raw.utf8))
            return (ids ?? []).compactMap { $0 }.filter(nonBlank)
        }
        guard raw.first == "{", raw.last == "}" else { return [] }
        var ids: [String] = []
        var field = ""
        var quoted = false
        var wasQuoted = false
        var escaped = false
        func finish() {
            if nonBlank(field) && (wasQuoted || field != "NULL") { ids.append(field) }
            field = ""
            wasQuoted = false
        }
        for character in raw.dropFirst().dropLast() {
            if escaped {
                field.append(character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "\"" {
                quoted.toggle()
                wasQuoted = true
            } else if !quoted && character == "," {
                finish()
            } else {
                field.append(character)
            }
        }
        guard !quoted && !escaped else { return [] }
        finish()
        return ids
    }

    static func request(for keys: ArraySlice<RailSegmentKey>) throws -> URLRequest {
        var request = URLRequest(url: URL(string: "https://birch.catenarymaps.org/rail_segment_routes")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 6
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Array(keys))
        return request
    }

    static func fetch(_ lookup: RouteClickLookup) async throws -> [RailSegmentRoute] {
        var results: [RailSegmentRoute] = []
        var seen = Set<[String]>()
        for batch in lookup.batches {
            try Task.checkCancellation()
            let request = try request(for: batch)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let response = response as? HTTPURLResponse,
                  (200...299).contains(response.statusCode) else {
                throw URLError(.badServerResponse)
            }
            let rows = try JSONDecoder().decode([RailSegmentRoute].self, from: data)
            try Task.checkCancellation()
            results += rows.filter { seen.insert([$0.chateau, $0.route_id]).inserted }
        }
        return results
    }
}
