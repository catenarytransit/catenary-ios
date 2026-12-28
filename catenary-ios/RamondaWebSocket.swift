import Foundation
import Combine

private struct RamondaSubscribeTrip: Encodable, Equatable {
    let type = "subscribe_trip"
    let chateau: String
    let tripID: String
    let routeID: String?
    let startDate: String?
    let startTime: String?
    var includeVehiclePositions = true
    let vehicleID: String?

    var identity: RamondaTripIdentity {
        .init(chateau: chateau, tripID: tripID, routeID: routeID, startDate: startDate, startTime: startTime)
    }

    enum CodingKeys: String, CodingKey {
        case type
        case chateau
        case tripID = "trip_id"
        case routeID = "route_id"
        case startDate = "start_date"
        case startTime = "start_time"
        case includeVehiclePositions = "include_vehicle_positions"
        case vehicleID = "vehicle_id"
    }
}

private struct RamondaUnsubscribeTrip: Encodable {
    let type = "unsubscribe_trip"
    let chateau: String
    let tripID: String?
    let routeID: String?
    let startDate: String?
    let startTime: String?

    enum CodingKeys: String, CodingKey {
        case type
        case chateau
        case tripID = "trip_id"
        case routeID = "route_id"
        case startDate = "start_date"
        case startTime = "start_time"
    }
}

@MainActor
final class RamondaWebSocket: NSObject, ObservableObject {
    static let shared = RamondaWebSocket()

    @Published private(set) var status = "disconnected"
    @Published private(set) var initialTrip: SingleTripDataResponse?
    @Published private(set) var tripUpdate: SingleTripRealtimeUpdate?
    @Published private(set) var tripVehicle: RamondaTrackedVehicle?
    @Published private(set) var physicalVehicle: RamondaTrackedVehicle?
    @Published private(set) var physicalAssignment: SingleTripSelection?
    @Published private(set) var errorMessage: String?

    private let decoder = RamondaMessageDecoder()
    private var tripGeneration = 0
    private var physicalGeneration = 0
    private var sendTask: Task<Void, Never>?
    private var pendingTripUpdate: SingleTripRealtimeUpdate?
    private var tripOwner: UUID?
    private var vehicleOwner: UUID?
    private var activeVehicle: RamondaPhysicalSubscription?

    private let encoder = JSONEncoder()
    private var session: URLSession!
    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var activeSubscription: RamondaSubscribeTrip?
    private var isStopping = false

    private override init() {
        super.init()
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 0
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    func subscribeTrip(
        chateau: String,
        tripID: String,
        routeID: String? = nil,
        startDate: String? = nil,
        startTime: String? = nil,
        vehicleID: String? = nil,
        owner: UUID
    ) {
        let subscription = RamondaSubscribeTrip(
            chateau: chateau,
            tripID: tripID,
            routeID: routeID,
            startDate: startDate,
            startTime: startTime,
            vehicleID: vehicleID
        )

        if let previous = activeSubscription, previous != subscription {
            sendTripUnsubscribe(previous)
        }
        tripGeneration &+= 1
        tripOwner = owner
        initialTrip = nil
        tripUpdate = nil
        pendingTripUpdate = nil
        tripVehicle = nil
        errorMessage = nil
        activeSubscription = subscription
        isStopping = false
        ensureConnection()
        if status == "connected" {
            send(subscription, context: "trip subscription")
        }
    }

    private func sendTripUnsubscribe(_ previous: RamondaSubscribeTrip) {
        guard status == "connected" else { return }
        send(RamondaUnsubscribeTrip(chateau: previous.chateau, tripID: previous.tripID,
            routeID: previous.routeID, startDate: previous.startDate, startTime: previous.startTime),
             context: "trip unsubscription")
    }

    func ownsTrip(_ owner: UUID) -> Bool { tripOwner == owner }

    func unsubscribeTrip(owner: UUID) {
        guard tripOwner == owner else { return }
        tripGeneration &+= 1
        if let previous = activeSubscription { sendTripUnsubscribe(previous) }
        activeSubscription = nil
        tripOwner = nil
        initialTrip = nil
        tripUpdate = nil
        pendingTripUpdate = nil
        tripVehicle = nil
        closeIfIdle()
    }

    func subscribeVehicle(chateau: String, vehicleID: String?, entityID: String?, owner: UUID) {
        if let previous = activeVehicle, status == "connected" {
            send(previous.removing, context: "vehicle unsubscription")
        }
        let subscription = RamondaPhysicalSubscription(type: "subscribe_vehicle",
            chateau: chateau, vehicleID: vehicleID, entityID: entityID)
        activeVehicle = subscription
        physicalGeneration &+= 1
        vehicleOwner = owner
        physicalVehicle = nil
        physicalAssignment = nil
        isStopping = false
        ensureConnection()
        if status == "connected" { send(subscription, context: "vehicle subscription") }
    }

    func unsubscribeVehicle(owner: UUID) {
        guard vehicleOwner == owner else { return }
        physicalGeneration &+= 1
        if let previous = activeVehicle, status == "connected" {
            send(previous.removing, context: "vehicle unsubscription")
        }
        activeVehicle = nil
        vehicleOwner = nil
        physicalVehicle = nil
        physicalAssignment = nil
        closeIfIdle()
    }

    private func closeIfIdle() {
        if activeSubscription == nil && activeVehicle == nil { disconnect() }
    }

    func disconnect() {
        isStopping = true
        tripGeneration &+= 1
        physicalGeneration &+= 1
        activeSubscription = nil
        activeVehicle = nil
        tripOwner = nil
        vehicleOwner = nil
        initialTrip = nil
        tripUpdate = nil
        pendingTripUpdate = nil
        tripVehicle = nil
        physicalVehicle = nil
        physicalAssignment = nil
        reconnectTask?.cancel()
        reconnectTask = nil
        stopLoops()
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
        status = "disconnected"
    }

    private func ensureConnection() {
        guard webSocketTask == nil, status != "connecting", status != "connected" else { return }
        guard let url = URL(string: "wss://ramonda.catenarymaps.org/ws/") else {
            errorMessage = L10n.string(
                "ramonda.invalid_url",
                defaultValue: "The live trip service URL is invalid."
            )
            status = "error"
            return
        }

        status = "connecting"
        let task = session.webSocketTask(with: url)
        webSocketTask = task
        task.resume()
        startReceiveLoop(for: task)
    }

    private func startReceiveLoop(for task: URLSessionWebSocketTask) {
        receiveTask?.cancel()
        receiveTask = Task { [weak self, weak task] in
            guard let task else { return }

            while !Task.isCancelled {
                do {
                    let message = try await task.receive()
                    guard let self, !Task.isCancelled, task === self.webSocketTask else { return }
                    await self.handle(message, task: task)
                } catch is CancellationError {
                    return
                } catch {
                    guard let self, !Task.isCancelled, task === self.webSocketTask else { return }
                    self.handleFailure(error)
                    return
                }
            }
        }
    }

    private func startPingLoop(for task: URLSessionWebSocketTask) {
        pingTask?.cancel()
        pingTask = Task { [weak self, weak task] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, let self, let task, self.status == "connected" else { return }

                do {
                    try await task.send(.string("{\"type\":\"ping\"}"))
                } catch {
                    self.handleFailure(error)
                    return
                }
            }
        }
    }

    private func handle(_ message: URLSessionWebSocketTask.Message, task: URLSessionWebSocketTask) async {
        let tripRevision = tripGeneration
        let physicalRevision = physicalGeneration
        do {
            let decoded = try await decoder.decode(message)
            guard !Task.isCancelled, task === webSocketTask else { return }
            switch decoded {
            case .initial(let identity, let trip):
                guard tripRevision == tripGeneration, let activeSubscription,
                      identity.map({ $0 == activeSubscription.identity }) ?? (trip.tripID == activeSubscription.tripID),
                      trip.chateau == nil || trip.chateau == activeSubscription.chateau else { return }
                initialTrip = trip
                errorMessage = nil
                if let update = pendingTripUpdate {
                    pendingTripUpdate = nil
                    tripUpdate = update
                }
            case .update(let identity, let update):
                guard tripRevision == tripGeneration, let activeSubscription,
                      identity.map({ $0 == activeSubscription.identity }) ?? (update.tripID == activeSubscription.tripID),
                      update.chateau == nil || update.chateau == activeSubscription.chateau else { return }
                if initialTrip == nil { pendingTripUpdate = update }
                else { tripUpdate = update }
            case .vehicle(let frame):
                if tripRevision == tripGeneration, let activeSubscription, frame.matches(activeSubscription) {
                    let vehicle = frame.preferred(vehicleID: activeSubscription.vehicleID)
                    if tripVehicle != vehicle { tripVehicle = vehicle }
                } else if physicalRevision == physicalGeneration, let activeVehicle, frame.matches(activeVehicle) {
                    let vehicle = frame.preferred(vehicleID: activeVehicle.vehicleID)
                    if physicalVehicle != vehicle { physicalVehicle = vehicle }
                    // An empty result is a missing position, not evidence of a trip change.
                    if let vehicle {
                        let assignment = vehicle.selection(chateau: frame.chateau)
                        if physicalAssignment != assignment { physicalAssignment = assignment }
                    }
                }
            case .error(let identity, let message):
                guard tripRevision == tripGeneration, activeSubscription != nil,
                      identity == nil || identity == activeSubscription?.identity else { return }
                errorMessage = message ?? L10n.string(
                    "ramonda.unknown_error",
                    defaultValue: "The live trip service returned an unknown error."
                )
            case .invalidInitial(let identity):
                guard tripRevision == tripGeneration, let activeSubscription,
                      identity == nil || identity == activeSubscription.identity, initialTrip == nil else { return }
                errorMessage = L10n.string("Unable to read trip details")
            case .ignored:
                break
            }
        } catch {
            // A malformed supplementary frame must not interrupt arrival data.
            return
        }
    }

    private func send<T: Encodable>(_ value: T, context: String) {
        guard let webSocketTask else { return }

        do {
            let data = try encoder.encode(value)
            guard let text = String(data: data, encoding: .utf8) else {
                throw RamondaSocketError.invalidUTF8
            }

            let previous = sendTask
            sendTask = Task { [weak self, weak webSocketTask] in
                await previous?.value
                guard !Task.isCancelled, let self, let webSocketTask, webSocketTask === self.webSocketTask else { return }
                do {
                    try await webSocketTask.send(.string(text))
                } catch {
                    guard webSocketTask === self.webSocketTask else { return }
                    self.errorMessage = L10n.format(
                        "ramonda.send_error",
                        defaultValue: "Unable to send %@: %@",
                        L10n.string(context),
                        error.localizedDescription
                    )
                    self.handleFailure(error)
                }
            }
        } catch {
            errorMessage = L10n.format(
                "ramonda.encode_error",
                defaultValue: "Unable to encode %@: %@",
                L10n.string(context),
                error.localizedDescription
            )
        }
    }

    private func didOpen(_ task: URLSessionWebSocketTask) {
        guard task === webSocketTask else { return }
        status = "connected"
        reconnectTask?.cancel()
        reconnectTask = nil
        startPingLoop(for: task)

        if let activeSubscription {
            send(activeSubscription, context: "trip subscription")
        }
        if let activeVehicle {
            send(activeVehicle, context: "vehicle subscription")
        }
    }

    private func didClose(_ task: URLSessionWebSocketTask) {
        guard task === webSocketTask else { return }
        stopLoops()
        webSocketTask = nil
        status = "disconnected"
        tripVehicle = nil
        physicalVehicle = nil
        scheduleReconnectIfNeeded()
    }

    private func handleFailure(_ error: Error) {
        guard webSocketTask != nil else { return }
        errorMessage = error.localizedDescription
        status = "error"
        stopLoops()
        webSocketTask?.cancel()
        webSocketTask = nil
        tripVehicle = nil
        physicalVehicle = nil
        scheduleReconnectIfNeeded()
    }

    private func scheduleReconnectIfNeeded() {
        guard !isStopping, activeSubscription != nil || activeVehicle != nil else { return }
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self else { return }
            self.ensureConnection()
        }
    }

    private func stopLoops() {
        receiveTask?.cancel()
        receiveTask = nil
        pingTask?.cancel()
        pingTask = nil
        sendTask?.cancel()
        sendTask = nil
    }
}

extension RamondaWebSocket: URLSessionWebSocketDelegate {
    nonisolated func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol protocol: String?
    ) {
        Task { @MainActor [weak self] in
            self?.didOpen(webSocketTask)
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        Task { @MainActor [weak self] in
            self?.didClose(webSocketTask)
        }
    }
}

private enum RamondaSocketError: LocalizedError {
    case invalidEnvelope
    case missingPayload
    case invalidUTF8

    var errorDescription: String? {
        switch self {
        case .invalidEnvelope:
            return L10n.string(
                "ramonda.invalid_envelope",
                defaultValue: "The server returned an invalid message."
            )
        case .missingPayload:
            return L10n.string(
                "ramonda.missing_payload",
                defaultValue: "The server message did not contain trip data."
            )
        case .invalidUTF8:
            return L10n.string(
                "ramonda.invalid_utf8",
                defaultValue: "The outgoing message could not be encoded as UTF-8."
            )
        }
    }
}

private enum RamondaMessage: Decodable {
    case initial(RamondaTripIdentity?, SingleTripDataResponse)
    case update(RamondaTripIdentity?, SingleTripRealtimeUpdate)
    case vehicle(RamondaVehicleFrame)
    case error(RamondaTripIdentity?, String?)
    case invalidInitial(RamondaTripIdentity?)
    case ignored

    private enum CodingKeys: String, CodingKey { case type, data, message, subscription }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(String.self, forKey: .type) {
        case "initial_trip":
            let identity = try container.decodeIfPresent(RamondaTripIdentity.self, forKey: .subscription)
            if let trip = try? container.decode(SingleTripDataResponse.self, forKey: .data) {
                self = .initial(identity, trip)
            } else {
                self = .invalidInitial(identity)
            }
        case "update_trip":
            self = .update(try container.decodeIfPresent(RamondaTripIdentity.self, forKey: .subscription), try container.decode(SingleTripRealtimeUpdate.self, forKey: .data))
        case "initial_vehicle", "update_vehicle", "vehicle_trip_changed":
            self = .vehicle(try RamondaVehicleFrame(from: decoder))
        case "error":
            self = .error(try container.decodeIfPresent(RamondaTripIdentity.self, forKey: .subscription),
                          try? container.decode(String.self, forKey: .message))
        default:
            self = .ignored
        }
    }
}

/// Keep decoding serial and outside the main actor; the receive loop awaits each frame.
private actor RamondaMessageDecoder {
    private let decoder = JSONDecoder()

    func decode(_ message: URLSessionWebSocketTask.Message) throws -> RamondaMessage {
        switch message {
        case .string(let text):
            return try decoder.decode(RamondaMessage.self, from: Data(text.utf8))
        case .data(let data):
            return try decoder.decode(RamondaMessage.self, from: data)
        @unknown default:
            return .ignored
        }
    }
}

private struct RamondaTripParams: Decodable, Equatable {
    let tripID: String
    let routeID: String?
    let startDate: String?
    let startTime: String?

    enum CodingKeys: String, CodingKey {
        case tripID = "trip_id", routeID = "route_id", startDate = "start_date", startTime = "start_time"
    }
}

private struct RamondaTripIdentity: Decodable, Hashable {
    let chateau: String
    let tripID: String
    let routeID: String?
    let startDate: String?
    let startTime: String?

    enum CodingKeys: String, CodingKey {
        case chateau, tripID = "trip_id", routeID = "route_id", startDate = "start_date", startTime = "start_time"
    }
}

private struct RamondaPhysicalSubscription: Encodable {
    let type: String
    let chateau: String
    let vehicleID: String?
    let entityID: String?

    enum CodingKeys: String, CodingKey {
        case type, chateau, vehicleID = "vehicle_id", entityID = "gtfs_rt_id"
    }

    var removing: Self {
        .init(type: "unsubscribe_vehicle", chateau: chateau, vehicleID: vehicleID, entityID: entityID)
    }
}

private struct RamondaVehicleFrame: Decodable {
    struct Query: Decodable {
        struct TripQuery: Decodable {
            let params: RamondaTripParams
            let vehicleID: String?
            enum CodingKeys: String, CodingKey { case params, vehicleID = "vehicle_id" }
        }
        struct VehicleQuery: Decodable {
            let vehicleID: String?
            let entityID: String?
            enum CodingKeys: String, CodingKey { case vehicleID = "vehicle_id", entityID = "gtfs_rt_id" }
        }
        let trip: TripQuery?
        let vehicle: VehicleQuery?
        enum CodingKeys: String, CodingKey { case trip = "Trip", vehicle = "Vehicle" }
    }

    let chateau: String
    let query: Query
    let vehicles: [RamondaTrackedVehicle]

    func matches(_ subscription: RamondaSubscribeTrip) -> Bool {
        guard chateau == subscription.chateau, let trip = query.trip else { return false }
        return trip.params.tripID == subscription.tripID
            && trip.params.routeID == subscription.routeID
            && trip.params.startDate == subscription.startDate
            && trip.params.startTime == subscription.startTime
            && trip.vehicleID == subscription.vehicleID
    }

    func matches(_ subscription: RamondaPhysicalSubscription) -> Bool {
        guard chateau == subscription.chateau, let vehicle = query.vehicle else { return false }
        return vehicle.vehicleID == subscription.vehicleID && vehicle.entityID == subscription.entityID
    }

    func preferred(vehicleID: String?) -> RamondaTrackedVehicle? {
        if let vehicleID, let exact = vehicles.first(where: { $0.position.vehicle?.id == vehicleID }) {
            return exact
        }
        return vehicles.sorted {
            ($0.position.timestamp ?? 0, $0.entityID) > ($1.position.timestamp ?? 0, $1.entityID)
        }.first
    }
}

struct RamondaTrackedVehicle: Decodable, Equatable {
    struct Position: Decodable, Equatable {
        struct Descriptor: Decodable, Equatable {
            let id: String?
            let label: String?
        }
        struct Trip: Decodable, Equatable {
            let tripID: String?
            let routeID: String?
            let startDate: String?
            let startTime: String?
            enum CodingKeys: String, CodingKey {
                case tripID = "trip_id", routeID = "route_id", startDate = "start_date", startTime = "start_time"
            }
        }
        let trip: Trip?
        let vehicle: Descriptor?
        let position: SingleTripVehiclePosition?
        let timestamp: Int64?
        let routeType: Int
        let occupancyStatus: Int?
        let occupancyPercentage: Int?
        enum CodingKeys: String, CodingKey {
            case trip, vehicle, position, timestamp, routeType = "route_type"
            case occupancyStatus = "occupancy_status", occupancyPercentage = "occupancy_percentage"
        }
    }
    let entityID: String
    let position: Position
    enum CodingKeys: String, CodingKey { case entityID = "entity_id", position }

    var coordinate: TransitMapCoordinate? {
        guard let latitude = position.position?.latitude, let longitude = position.position?.longitude else { return nil }
        let coordinate = TransitMapCoordinate(latitude: latitude, longitude: longitude)
        return coordinate.isValid ? coordinate : nil
    }

    var metadata: SingleTripVehicleRealtimeData {
        let occupancy = ["EMPTY", "MANY_SEATS_AVAILABLE", "FEW_SEATS_AVAILABLE", "STANDING_ROOM_ONLY",
                         "CRUSHED_STANDING_ROOM_ONLY", "FULL", "NOT_ACCEPTING_PASSENGERS",
                         "NO_DATA_AVAILABLE", "NOT_BOARDABLE"]
        let status = position.occupancyStatus.flatMap { occupancy.indices.contains($0) ? occupancy[$0] : nil }
        return .init(timestamp: position.timestamp, position: position.position,
                     occupancyStatus: status, occupancyPercentage: position.occupancyPercentage,
                     vehicle: .init(id: position.vehicle?.id, label: position.vehicle?.label,
                                    licensePlate: nil, wheelchairAccessible: nil), trip: nil)
    }

    func selection(chateau: String) -> SingleTripSelection? {
        guard let trip = position.trip, let tripID = trip.tripID, !tripID.isEmpty else { return nil }
        return .init(chateauID: chateau, tripID: tripID, routeID: trip.routeID,
                     startTime: trip.startTime, startDate: trip.startDate?.replacingOccurrences(of: "-", with: ""),
                     vehicleID: position.vehicle?.id, routeType: position.routeType)
    }
}

// A journey owns a separate connection with all of its distinct transit trips.
// This never replaces the single-trip/physical-vehicle subscription.
@MainActor
final class JourneyLivePresentation: ObservableObject {
    @Published private(set) var itinerary: DirectionsItinerary?
    private var owner: String?
    private var generation = UUID()

    func visible(_ base: DirectionsItinerary) -> DirectionsItinerary {
        owner == base.identity ? itinerary ?? base : base
    }

    func observe(_ base: DirectionsItinerary?, allowPast: Bool = false) async {
        let revision = UUID()
        generation = revision
        guard let base else { owner = nil; itinerary = nil; return }
        if owner != base.identity { owner = base.identity; itinerary = base }
        let subscriptions = base.legs.compactMap { leg -> RamondaSubscribeTrip? in
            guard let trip = leg.singleTripInfo, let tripID = trip.tripID else { return nil }
            return RamondaSubscribeTrip(chateau: trip.chateauID, tripID: tripID, routeID: trip.routeID,
                startDate: trip.startDate, startTime: trip.startTime, includeVehiclePositions: false, vehicleID: nil)
        }
        let distinct = Dictionary(subscriptions.map { ($0.identity, $0) }, uniquingKeysWith: { first, _ in first })
        guard !distinct.isEmpty, let url = URL(string: "wss://ramonda.catenarymaps.org/ws/"),
              allowPast || !base.journeyEnded(at: Date().addingTimeInterval(-3600)) else { return }
        var initial: [RamondaTripIdentity: SingleTripDataResponse] = [:]
        var updates: [RamondaTripIdentity: SingleTripRealtimeUpdate] = [:]
        let decoder = RamondaMessageDecoder()
        let encoder = JSONEncoder()

        func resolve(_ identity: RamondaTripIdentity?, tripID: String?, chateau: String?) -> RamondaTripIdentity? {
            if let identity { return distinct[identity] == nil ? nil : identity }
            let matches = distinct.keys.filter { $0.tripID == tripID && (chateau == nil || $0.chateau == chateau) }
            return matches.count == 1 ? matches.first : nil
        }
        while !Task.isCancelled, generation == revision {
            let socket = URLSession.shared.webSocketTask(with: url)
            socket.resume()
            do {
                try await withTaskCancellationHandler {
                    for subscription in distinct.values {
                        let data = try encoder.encode(subscription)
                        try await socket.send(.string(String(decoding: data, as: UTF8.self)))
                    }
                    while !Task.isCancelled, generation == revision {
                        let message = try await socket.receive()
                        guard let frame = try? await decoder.decode(message), !Task.isCancelled, generation == revision else { continue }
                        switch frame {
                        case .initial(let identity, let trip):
                            guard let key = resolve(identity, tripID: trip.tripID, chateau: trip.chateau) else { continue }
                            initial[key] = trip
                        case .update(let identity, let update):
                            guard let key = resolve(identity, tripID: update.tripID, chateau: update.chateau) else { continue }
                            updates[key] = update
                        default: continue
                        }
                        var revised = base
                        for index in revised.legs.indices {
                            guard let trip = revised.legs[index].singleTripInfo, let tripID = trip.tripID else { continue }
                            let key = RamondaTripIdentity(chateau: trip.chateauID, tripID: tripID, routeID: trip.routeID,
                                startDate: trip.startDate, startTime: trip.startTime)
                            guard let data = initial[key] else { continue }
                            revised.legs[index] = revised.legs[index].applyingTripSnapshot(data, update: updates[key])
                        }
                        // Keep the original identity for navigation/saving; do not reset the UI on a live update.
                        revised.id = base.identity
                        if let first = revised.legs.first, !first.street, let departure = first.departureCurrentTime {
                            revised.startTime = departure
                        }
                        if let last = revised.legs.last, !last.street, let arrival = last.arrivalCurrentTime {
                            revised.endTime = arrival
                        }
                        if revised.startTime != base.startTime || revised.endTime != base.endTime { revised.duration = nil }
                        if revised != itinerary { itinerary = revised }
                    }
                } onCancel: {
                    socket.cancel(with: .normalClosure, reason: nil)
                }
            } catch {
                // The last complete presentation remains available while reconnecting.
            }
            socket.cancel(with: .normalClosure, reason: nil)
            if !Task.isCancelled { try? await Task.sleep(for: .seconds(5)) }
        }
    }
}
