import Foundation

// Ported from catenary-compose TripPlannerModels.kt. Keep Edelweiss field names and units.
/// OJP-style v2 event: an estimated or recorded event is the sole evidence
/// of realtime, so an explicit on-time update is displayed as +0'.
struct DirectionsEventTime: Codable, Equatable, Sendable {
    var timetabledTime: String? = nil
    var estimatedTime: String? = nil
    var recordedAtTime: String? = nil

    enum CodingKeys: String, CodingKey {
        case timetabledTime = "TimetabledTime"
        case estimatedTime = "EstimatedTime"
        case recordedAtTime = "RecordedAtTime"
    }

    var effectiveTime: String? { recordedAtTime ?? estimatedTime ?? timetabledTime }
    var delaySeconds: Int64? {
        guard let baseline = directionsDate(timetabledTime),
              let realtime = directionsDate(recordedAtTime ?? estimatedTime) else { return nil }
        return Int64(realtime.timeIntervalSince(baseline).rounded())
    }
}

func directionsDelayLabel(_ delaySeconds: Int64?) -> String? {
    guard let delaySeconds else { return nil }
    let minutes = Int((Double(abs(delaySeconds)) / 60).rounded())
    return (delaySeconds < 0 ? "-" : "+") + String(minutes) + "'"
}

struct DirectionsLocation: Codable, Equatable, Sendable {
    var name: String
    var lat: Double
    var lon: Double
    var isCurrentLocation = false
    var isMapLocation = false
    var isValid: Bool { lat.isFinite && lon.isFinite && (-90...90).contains(lat) && (-180...180).contains(lon) }
}

struct DirectionsPoint: Codable, Equatable, Sendable {
    var stopId: String? = nil
    var name: String?
    var lat: Double?
    var lon: Double?
    var platform: String?
    var timezone: String? = nil
    var platformCode: String?
    var plannedQuay: String? = nil
    var estimatedQuay: String? = nil
    var serviceDeparture: DirectionsEventTime? = nil
    var serviceArrival: DirectionsEventTime? = nil
    var notServicedStop: Bool? = nil
    var noBoardingAtStop: Bool? = nil
    var noAlightingAtStop: Bool? = nil

    enum CodingKeys: String, CodingKey {
        case stopId, name, lat, lon, platform, timezone, platformCode
        case plannedQuay = "PlannedQuay"
        case estimatedQuay = "EstimatedQuay"
        case serviceDeparture = "ServiceDeparture"
        case serviceArrival = "ServiceArrival"
        case notServicedStop = "NotServicedStop"
        case noBoardingAtStop = "NoBoardingAtStop"
        case noAlightingAtStop = "NoAlightingAtStop"
    }

    var location: DirectionsLocation? {
        guard let lat, let lon else { return nil }
        let result = DirectionsLocation(name: name ?? "", lat: lat, lon: lon)
        return result.isValid ? result : nil
    }
}
struct DirectionsStop: Codable, Equatable, Sendable {
    var name: String?
    var arrival: String?
    var departure: String?
    var scheduledArrival: String?
    var scheduledDeparture: String?
    var timezone: String? = nil
    var stopId: String? = nil
    var serviceDeparture: DirectionsEventTime? = nil
    var serviceArrival: DirectionsEventTime? = nil
    var plannedQuay: String? = nil
    var estimatedQuay: String? = nil
    var notServicedStop: Bool? = nil
    var noBoardingAtStop: Bool? = nil
    var noAlightingAtStop: Bool? = nil

    enum CodingKeys: String, CodingKey {
        case name, arrival, departure, scheduledArrival, scheduledDeparture, timezone, stopId
        case serviceDeparture = "ServiceDeparture"
        case serviceArrival = "ServiceArrival"
        case plannedQuay = "PlannedQuay"
        case estimatedQuay = "EstimatedQuay"
        case notServicedStop = "NotServicedStop"
        case noBoardingAtStop = "NoBoardingAtStop"
        case noAlightingAtStop = "NoAlightingAtStop"
    }
}
struct DirectionsGeometry: Codable, Equatable, Sendable {
    var points: String?
    var precision: Int?
}
struct DirectionsLeg: Codable, Equatable, Sendable {
    var mode: String
    var duration: Double?
    var startTime: String?
    var endTime: String?
    var routeColor: String?
    var routeTextColor: String?
    var routeShortName: String?
    var routeLongName: String?
    var routeId: String?
    var routeType: Int?
    var chateau: String?
    var tripShortName: String?
    var from: DirectionsPoint?
    var to: DirectionsPoint?
    var fromPlatform: String?
    var toPlatform: String?
    var intermediateStops: [DirectionsStop]?
    var legGeometry: DirectionsGeometry?
    var headsign: String?
    var tripId: String? = nil
    var tripStartDate: String? = nil
    var tripStartTime: String? = nil
    var fromStopSequence: Int? = nil
    var toStopSequence: Int? = nil
    var serviceDeparture: DirectionsEventTime? = nil
    var serviceArrival: DirectionsEventTime? = nil
    var cancelled: Bool? = nil

    enum CodingKeys: String, CodingKey {
        case mode, duration, startTime, endTime, routeColor, routeTextColor
        case routeShortName, routeLongName, routeId, routeType, chateau
        case tripShortName, from, to, fromPlatform, toPlatform
        case intermediateStops, legGeometry, headsign, tripId, tripStartDate, tripStartTime
        case fromStopSequence, toStopSequence, cancelled
        case serviceDeparture = "ServiceDeparture"
        case serviceArrival = "ServiceArrival"
    }

    var departureEvent: DirectionsEventTime? { serviceDeparture ?? from?.serviceDeparture }
    var arrivalEvent: DirectionsEventTime? { serviceArrival ?? to?.serviceArrival }
    var departureDelaySeconds: Int64? { departureEvent?.delaySeconds }
    var arrivalDelaySeconds: Int64? { arrivalEvent?.delaySeconds }
    var departureCurrentTime: String? { departureEvent?.effectiveTime ?? startTime }
    var arrivalCurrentTime: String? { arrivalEvent?.effectiveTime ?? endTime }
    var street: Bool { ["WALK", "BIKE", "BICYCLE"].contains(mode.uppercased()) }
    var label: String { routeShortName ?? routeLongName ?? routeId ?? mode.capitalized }
    var seconds: Double { directionsDuration(duration, startTime, endTime) }
}
struct DirectionsItinerary: Codable, Equatable, Sendable {
    var startTime: String
    var endTime: String
    var duration: Double?
    var transfers: Int?
    var legs: [DirectionsLeg]
    var id: String?
    var seconds: Double { directionsDuration(duration, startTime, endTime) }
    var canBeSaved: Bool { (directionsDate(endTime) ?? .distantPast) > Date() }
    /// Stable key for dedup/selection across pages; falls back to a structural fingerprint when the backend omits `id`.
    var identity: String {
        if let id, !id.isEmpty { return id }
        let legsPart = legs.map {
            "\($0.mode)|\($0.startTime ?? "")|\($0.endTime ?? "")|\($0.routeId ?? "")|\($0.from?.name ?? "")|\($0.to?.name ?? "")"
        }.joined(separator: ";")
        return "\(startTime)|\(endTime)|\(legsPart)"
    }
}
struct DirectionsPlan: Codable, Sendable {
    var itineraries: [DirectionsItinerary]?
    var direct: [DirectionsItinerary]?
    var previousPageCursor: String?
    var nextPageCursor: String?
    var journeys: [DirectionsItinerary] {
        ((itineraries ?? []) + (direct ?? [])).filter {
            directionsDate($0.startTime) != nil && directionsDate($0.endTime) != nil
        }
    }
}
enum DirectionsPublicTransportMode: String, Codable, CaseIterable, Hashable, Sendable {
    case train = "TRAIN", bus = "BUS", metro = "METRO", tram = "TRAM", boat = "BOAT"
    case funicular = "FUNICULAR", aerialTramway = "AERIAL_TRAMWAY", coach = "COACH"
}

struct DirectionsOptions: Codable, Equatable, Sendable {
    var cycling = false
    var walkingPace = 840.0 // seconds per kilometre
    var cyclingKmh = 16.0
    var accessSeconds = 900.0
    var egressSeconds = 900.0
    var directSeconds = 1800.0
    var filterTransportModes = false
    var transportModes = Set(DirectionsPublicTransportMode.allCases)

    init(cycling: Bool = false, walkingPace: Double = 840, cyclingKmh: Double = 16,
         accessSeconds: Double = 900, egressSeconds: Double = 900, directSeconds: Double = 1800,
         filterTransportModes: Bool = false,
         transportModes: Set<DirectionsPublicTransportMode> = Set(DirectionsPublicTransportMode.allCases)) {
        self.cycling = cycling; self.walkingPace = walkingPace; self.cyclingKmh = cyclingKmh
        self.accessSeconds = accessSeconds; self.egressSeconds = egressSeconds; self.directSeconds = directSeconds
        self.filterTransportModes = filterTransportModes; self.transportModes = transportModes
    }

    private enum CodingKeys: String, CodingKey {
        case cycling, walkingPace, cyclingKmh, accessSeconds, egressSeconds, directSeconds
        case filterTransportModes, transportModes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(cycling: try c.decodeIfPresent(Bool.self, forKey: .cycling) ?? false,
                  walkingPace: try c.decodeIfPresent(Double.self, forKey: .walkingPace) ?? 840,
                  cyclingKmh: try c.decodeIfPresent(Double.self, forKey: .cyclingKmh) ?? 16,
                  accessSeconds: try c.decodeIfPresent(Double.self, forKey: .accessSeconds) ?? 900,
                  egressSeconds: try c.decodeIfPresent(Double.self, forKey: .egressSeconds) ?? 900,
                  directSeconds: try c.decodeIfPresent(Double.self, forKey: .directSeconds) ?? 1800,
                  filterTransportModes: try c.decodeIfPresent(Bool.self, forKey: .filterTransportModes) ?? false,
                  transportModes: try c.decodeIfPresent(Set<DirectionsPublicTransportMode>.self, forKey: .transportModes)
                    ?? Set(DirectionsPublicTransportMode.allCases))
    }

    var valid: Bool {
        walkingPace.isFinite && walkingPace > 0 && cyclingKmh.isFinite && cyclingKmh > 0 &&
            [accessSeconds, egressSeconds, directSeconds].allSatisfy { $0.isFinite && $0 >= 0 }
    }
}

// Long-lived preferences, independent of completed journeys and the session cache.
enum DirectionsOptionsStore {
    private static let key = "tripPlanner.options.v1"
    static func read(defaults: UserDefaults = .standard) -> DirectionsOptions? {
        guard defaults.object(forKey: key) != nil else { return nil }
        guard let data = defaults.data(forKey: key),
              let value = try? JSONDecoder().decode(DirectionsOptions.self, from: data), value.valid
        else { return DirectionsOptions() }
        return value
    }
    static func write(_ options: DirectionsOptions, defaults: UserDefaults = .standard) {
        guard options.valid, let data = try? JSONEncoder().encode(options) else { return }
        defaults.set(data, forKey: key)
    }
}

struct JourneyVehicleIdentity: Hashable, Sendable {
    let chateau: String
    let tripID: String
    let routeID: String?
    let startDate: String?
    let startTime: String?

    // Spruce must explicitly identify the trip and every requested run field.
    // A label obtained from a trip-specific Ramonda subscription may omit fields,
    // but must never contradict any reported identity.
    func matches(tripID: String?, routeID: String?, startDate: String?, startTime: String?,
                 allowMissing: Bool = false) -> Bool {
        func compatible(_ expected: String?, _ reported: String?) -> Bool {
            guard let expected else { return true }
            if allowMissing && reported == nil { return true }
            return expected == reported
        }
        return compatible(self.tripID, tripID) && compatible(self.routeID, routeID)
            && compatible(self.startDate, startDate) && compatible(self.startTime, startTime)
    }
}

extension DirectionsLeg {
    var journeyVehicleIdentity: JourneyVehicleIdentity? {
        guard !street, cancelled != true, let chateau, !chateau.isEmpty,
              let tripId, !tripId.isEmpty else { return nil }
        return JourneyVehicleIdentity(chateau: chateau, tripID: tripId, routeID: routeId,
                                      startDate: tripStartDate, startTime: tripStartTime)
    }
}
struct DirectionsRequest: Codable {
    struct Point: Codable { let lat: Double; let lon: Double }
    let from: Point
    let to: Point
    let departure_unix_seconds: Int64?
    let arrival_unix_seconds: Int64?
    let preTransitModes: [String]
    let postTransitModes: [String]
    let pedestrianSpeed: Double
    let cyclingSpeed: Double
    let maxPreTransitTime: Int
    let maxPostTransitTime: Int
    let maxDirectTime: Int
    struct TransportFilter: Codable {
        let exclude: Bool
        let ptModes: [DirectionsPublicTransportMode]
    }
    var modeAndModeOfOperationFilter: [TransportFilter]?
    let detailed_legs = true
    let timetable_view = true
    let timeout_seconds = 8
    var page_cursor: String?
    var number_of_results_before = 0
    var number_of_results_after = 0
    var request_id: String?

    init(from: DirectionsLocation, to: DirectionsLocation, date: Date, arriveBy: Bool, options: DirectionsOptions) throws {
        guard from.isValid, to.isValid,
              options.walkingPace.isFinite, options.walkingPace > 0,
              options.cyclingKmh.isFinite, options.cyclingKmh > 0,
              [options.accessSeconds, options.egressSeconds, options.directSeconds].allSatisfy({ $0.isFinite }) else {
            throw DirectionsError.invalidRequest
        }
        // Match Edelweiss's 1...3600-second contract for every travel-time budget.
        func budget(_ seconds: Double) -> Int { Int(min(3600, max(1, seconds))) }
        self.from = Point(lat: from.lat, lon: from.lon)
        self.to = Point(lat: to.lat, lon: to.lon)
        let epoch = Int64(date.timeIntervalSince1970)
        departure_unix_seconds = arriveBy ? nil : epoch
        arrival_unix_seconds = arriveBy ? epoch : nil
        preTransitModes = [options.cycling ? "BIKE" : "WALK"]
        postTransitModes = preTransitModes
        pedestrianSpeed = 1000 / options.walkingPace
        cyclingSpeed = options.cyclingKmh / 3.6
        maxPreTransitTime = budget(options.accessSeconds)
        maxPostTransitTime = budget(options.egressSeconds)
        maxDirectTime = budget(options.directSeconds)
        if options.filterTransportModes {
            let selected = DirectionsPublicTransportMode.allCases.filter { options.transportModes.contains($0) }
            // Edelweiss rejects an empty ptModes array. Include then exclude TRAIN
            // to represent an empty public-transport mask, preserving direct walk/bike.
            modeAndModeOfOperationFilter = selected.isEmpty
                ? [TransportFilter(exclude: false, ptModes: [.train]), TransportFilter(exclude: true, ptModes: [.train])]
                : [TransportFilter(exclude: false, ptModes: selected)]
        }
    }
}
private extension Int {
    func clamped(to range: ClosedRange<Int>) -> Int { Swift.min(Swift.max(self, range.lowerBound), range.upperBound) }
}
enum DirectionsError: LocalizedError {
    case invalidRequest
    case http(Int)
    var errorDescription: String? {
        switch self {
        case .invalidRequest: return "Choose valid locations and travel options."
        case .http(let code): return "Unable to plan journey (HTTP \(code)). Please try again."
        }
    }
}
func directionsDate(_ raw: String?) -> Date? {
    guard let raw else { return nil }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.date(from: raw) ?? ISO8601DateFormatter().date(from: raw)
}
private func directionsDuration(_ duration: Double?, _ start: String?, _ end: String?) -> Double {
    if let duration, duration.isFinite { return max(0, duration) }
    guard let a = directionsDate(start), let b = directionsDate(end) else { return 0 }
    return max(0, b.timeIntervalSince(a))
}
