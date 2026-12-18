import Foundation

struct RailSegmentKey: Hashable, Codable {
    let onestop_feed_id: String
    let chateau: String
    let group_id: String
    let segment_id: String
}

struct RouteClickLookup: Hashable {
    let segments: [RailSegmentKey]
}

struct RailSegmentRoute: Decodable {
    let chateau: String
    let route_id: String
    let name: String?
    let color: String?

    var displayName: String {
        var label = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = " · " + route_id
        if label.hasSuffix(suffix) { label.removeLast(suffix.count) }
        return label.isEmpty || label == route_id ? "Rail" : label
    }
}

enum RouteClickAPI {
    // PostGIS shape tiles use PostgreSQL text arrays, while rail tiles use JSON.
    static func routeIDs(_ value: Any?) -> [String] {
        if let ids = value as? [String] { return ids.filter { !$0.isEmpty } }
        guard let raw = value as? String else { return [] }
        if raw.first == "[" {
            let ids = try? JSONDecoder().decode([String?].self, from: Data(raw.utf8))
            return (ids ?? []).compactMap { $0 }.filter { !$0.isEmpty }
        }
        guard raw.first == "{", raw.last == "}" else { return [] }
        var ids: [String] = []
        var field = ""
        var quoted = false
        var wasQuoted = false
        var escaped = false
        func finish() {
            if !field.isEmpty && (wasQuoted || field != "NULL") { ids.append(field) }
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
        var remaining = lookup.segments[...]
        while !remaining.isEmpty {
            try Task.checkCancellation()
            let batch = remaining.prefix(64)
            let request = try request(for: batch)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let response = response as? HTTPURLResponse,
                  (200...299).contains(response.statusCode) else {
                throw URLError(.badServerResponse)
            }
            results += try JSONDecoder().decode([RailSegmentRoute].self, from: data)
            remaining = remaining.dropFirst(batch.count)
        }
        return results
    }
}
