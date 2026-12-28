import Combine
import Foundation
import SwiftUI

private struct RoutePatternStop: Decodable, Sendable {
    let name: String
    let latitude: Double
    let longitude: Double
    let parentStation: String?
    enum CodingKeys: String, CodingKey {
        case name, latitude, longitude
        case parentStation = "parent_station"
    }
}

private struct RoutePatternRow: Decodable, Sendable {
    let stopID: String
    let stopSequence: Int
    enum CodingKeys: String, CodingKey {
        case stopID = "stop_id"
        case stopSequence = "stop_sequence"
    }
}

private struct RouteDirectionMetadata: Decodable, Sendable {
    let directionPatternID: String
    let parentID: String?
    let headsign: String
    let shapeID: String?
    enum CodingKeys: String, CodingKey {
        case directionPatternID = "direction_pattern_id"
        case parentID = "direction_pattern_id_parents"
        case headsign = "headsign_or_destination"
        case shapeID = "gtfs_shape_id"
    }
}

private struct RoutePattern: Decodable, Sendable {
    let directionPattern: RouteDirectionMetadata
    let rows: [RoutePatternRow]
    enum CodingKeys: String, CodingKey {
        case directionPattern = "direction_pattern"
        case rows
    }
}

private struct RouteShapeResponse: Decodable, Sendable {
    let polyline: String?
}

private struct RouteScreenResponse: Decodable, Sendable {
    let color: String
    let textColor: String
    let agencyName: String?
    let shortName: String?
    let longName: String?
    let url: String?
    let routeType: Int?
    let gtfsDescription: String?
    let alerts: [String: SingleTripAlert]
    let directionPatterns: [String: RoutePattern]
    let shapesPolyline: [String: String]
    let stops: [String: RoutePatternStop]
    let connections: ContextStopConnections

    enum CodingKeys: String, CodingKey {
        case color
        case textColor = "text_color"
        case agencyName = "agency_name"
        case shortName = "short_name"
        case longName = "long_name"
        case url
        case routeType = "route_type"
        case gtfsDescription = "gtfs_desc"
        case alerts = "alert_id_to_alert"
        case directionPatterns = "direction_patterns"
        case shapesPolyline = "shapes_polyline"
        case stops
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        color = try container.decodeIfPresent(String.self, forKey: .color) ?? "007AFF"
        textColor = try container.decodeIfPresent(String.self, forKey: .textColor) ?? "FFFFFF"
        agencyName = try container.decodeIfPresent(String.self, forKey: .agencyName)
        shortName = try container.decodeIfPresent(String.self, forKey: .shortName)
        longName = try container.decodeIfPresent(String.self, forKey: .longName)
        url = try container.decodeIfPresent(String.self, forKey: .url)
        routeType = try container.decodeIfPresent(Int.self, forKey: .routeType)
        gtfsDescription = try container.decodeIfPresent(String.self, forKey: .gtfsDescription)
        alerts = try container.decodeIfPresent([String: SingleTripAlert].self, forKey: .alerts) ?? [:]
        directionPatterns = try container.decodeIfPresent([String: RoutePattern].self, forKey: .directionPatterns) ?? [:]
        shapesPolyline = try container.decodeIfPresent([String: String].self, forKey: .shapesPolyline) ?? [:]
        stops = try container.decodeIfPresent([String: RoutePatternStop].self, forKey: .stops) ?? [:]
        connections = try ContextStopConnections(from: decoder)
    }
}

@MainActor
private final class RouteScreenViewModel: ObservableObject {
    @Published private(set) var route: RouteScreenResponse?
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var loadedShapes: [String: String] = [:]

    private let chateauID: String
    private let routeID: String

    init(chateauID: String, routeID: String) {
        self.chateauID = chateauID
        self.routeID = routeID
    }

    func loadShape(_ shapeID: String) async {
        guard loadedShapes[shapeID] == nil else { return }
        var url = URLComponents(string: "https://birch.catenarymaps.org/get_shape")!
        url.queryItems = [URLQueryItem(name: "chateau", value: chateauID),
                          URLQueryItem(name: "shape_id", value: shapeID),
                          URLQueryItem(name: "format", value: "polyline")]
        guard let endpoint = url.url else { return }
        do {
            let (data, _) = try await URLSession.shared.data(from: endpoint)
            let decoded = try await Task.detached(priority: .userInitiated) {
                try JSONDecoder().decode(RouteShapeResponse.self, from: data)
            }.value
            try Task.checkCancellation()
            if let value = decoded.polyline {
                loadedShapes[shapeID] = value
            }
        } catch { /* Keep stops usable when optional shape fetch fails. */ }
    }

    func load() async {
        isLoading = true
        errorMessage = nil

        var components = URLComponents(string: "https://birch.catenarymaps.org/route_info")!
        components.queryItems = [
            URLQueryItem(name: "chateau", value: chateauID),
            URLQueryItem(name: "route_id", value: routeID)
        ]

        guard let url = components.url else {
            isLoading = false
            errorMessage = URLError(.badURL).localizedDescription
            return
        }

        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
            let decoded = try await Task.detached(priority: .userInitiated) {
                try JSONDecoder().decode(RouteScreenResponse.self, from: data)
            }.value
            try Task.checkCancellation()
            route = decoded
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}

struct RouteScreen: View {
    let chateauID: String
    let routeID: String

    @StateObject private var model: RouteScreenViewModel
    @State private var alertsPresented = false
    @EnvironmentObject private var viewObject: viewObject
    @State private var activePatternID: String?
    private var mapContextID: String { chateauID + "|route|" + routeID }

    init(chateauID: String, routeID: String) {
        self.chateauID = chateauID
        self.routeID = routeID
        _model = StateObject(
            wrappedValue: RouteScreenViewModel(chateauID: chateauID, routeID: routeID)
        )
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if let route = model.route {
                    RouteHeading(
                        color: route.color,
                        textColor: route.textColor,
                        routeType: route.routeType,
                        agencyName: route.agencyName,
                        routeID: routeID,
                        shortName: route.shortName,
                        longName: route.longName,
                        description: route.gtfsDescription,
                        chateauID: chateauID,
                        isCompact: false
                    )

                    if !route.directionPatterns.isEmpty {
                        Text("Directions")
                            .font(.headline)
                        ForEach(Array(route.directionPatterns.keys.sorted()), id: \.self) { key in
                            if let pattern = route.directionPatterns[key] {
                                Button {
                                    activePatternID = key
                                    updateRouteContext()
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading) {
                                            Text(pattern.directionPattern.headsign)
                                            Text("\(pattern.rows.count) stops")
                                                .font(.caption)
                                        }
                                        Spacer()
                                        if activePatternID == key {
                                            Image(systemName: "checkmark.circle.fill")
                                        }
                                    }
                                    .padding(10)
                                    .background(Color.secondary.opacity(activePatternID == key ? 0.18 : 0.07),
                                                in: RoundedRectangle(cornerRadius: 9))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        if let activePatternID,
                           let pattern = route.directionPatterns[activePatternID] {
                            Text("Stops").font(.headline).padding(.top, 8)
                            ForEach(Array(pattern.rows.sorted(by: { $0.stopSequence < $1.stopSequence }).enumerated()), id: \.offset) { index, row in
                                if let stop = route.stops[row.stopID] {
                                    Button {
                                        viewObject.push(.stop(chateauID: chateauID, stopID: row.stopID))
                                    } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: index == 0 || index == pattern.rows.count - 1
                                                  ? "largecircle.fill.circle" : "circle")
                                                .foregroundStyle(Color(catenaryHex: route.color) ?? .accentColor)
                                            Text(stop.name)
                                                .foregroundStyle(.primary)
                                            Spacer()
                                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                                        }
                                        .frame(minHeight: 44)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    if !route.alerts.isEmpty {
                        ServiceAlertsLink(alerts: route.alerts) {
                            alertsPresented = true
                        }
                    }

                    if let routeURL = route.url.flatMap(URL.init(string:)) {
                        Link(destination: routeURL) {
                            Label("Route website", systemImage: "safari")
                        }
                        .buttonStyle(.bordered)
                    }
                } else if model.isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 32)
                } else if let errorMessage = model.errorMessage {
                    CatenaryUnavailableView {
                        Label("Unable to load route", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(errorMessage)
                    } actions: {
                        Button("Retry") {
                            Task { await model.load() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .task(id: "\(chateauID)|\(routeID)") {
            await model.load()
            if activePatternID == nil {
                activePatternID = model.route?.directionPatterns.keys.sorted().first
            }
            updateRouteContext()
        }
        .catenaryOnChange(of: activePatternID) { _, _ in updateRouteContext() }
        .catenaryOnChange(of: model.loadedShapes) { _, _ in updateRouteContext() }
        .onDisappear { viewObject.clearSelectedTransitContext(id: mapContextID) }
        .fullScreenCover(isPresented: $alertsPresented) {
            ServiceAlertsScreen(
                alerts: model.route?.alerts ?? [:],
                defaultTimezone: nil,
                chateauID: chateauID
            )
        }
    }
    private func updateRouteContext() {
        guard let route = model.route,
              let id = activePatternID,
              let pattern = route.directionPatterns[id] else { return }
        let rows = pattern.rows.sorted { $0.stopSequence < $1.stopSequence }
        let candidates = rows.compactMap { row -> (id: String, name: String, coordinate: TransitMapCoordinate, score: Int)? in
            guard let child = route.stops[row.stopID] else { return nil }
            // Keep existing platform marker positions; aggregate their parent
            // station connections for ranking without moving the marker.
            let coordinate = TransitMapCoordinate(latitude: child.latitude, longitude: child.longitude)
            guard coordinate.isValid else { return nil }
            let score = route.connections.score(
                stopIDs: [row.stopID] + (child.parentStation.map { [$0] } ?? []),
                chateauID: chateauID, routeID: routeID
            )
            return (row.stopID, child.name, coordinate, score)
        }
        let ranks = ContextStopLabels.rank(candidates.map {
            ContextStopLabelCandidate(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude,
                                      connectionScore: $0.score)
        }, routeType: route.routeType)
        // Retain the best-ranked occurrence when a route pattern visits the
        // same stop twice, so a circular route's terminus cannot be lost.
        let indices = candidates.indices.sorted {
            ranks[$0].sortKey == ranks[$1].sortKey ? $0 < $1 : ranks[$0].sortKey < ranks[$1].sortKey
        }
        var seen = Set<String>()
        let stops = indices.compactMap { index -> TransitMapStop? in
            let stop = candidates[index]
            guard seen.insert(stop.id).inserted else { return nil }
            return TransitMapStop(id: stop.id, name: stop.name, label: stop.name,
                                  coordinate: stop.coordinate, labelRank: ranks[index])
        }
        let shapeID = pattern.directionPattern.shapeID
        let encoded = shapeID.flatMap { route.shapesPolyline[$0] ?? model.loadedShapes[$0] }
        viewObject.setSelectedTransitContext(SelectedTransitMapContext(
            id: mapContextID, colorHex: route.color,
            line: TransitPolylineDecoder.decode(encoded), stops: stops
        ))
        if let shapeID, encoded == nil {
            Task { await model.loadShape(shapeID) }
        }
    }

}
