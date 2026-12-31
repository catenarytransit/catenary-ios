import Foundation

struct JourneyTripEndpoint: Codable, Hashable, Sendable {
    let stopID: String
    let sequence: Int?
    let time: Int64
}

struct JourneyTripSegment: Codable, Hashable, Sendable {
    let from: JourneyTripEndpoint
    let to: JourneyTripEndpoint

    var identity: String {
        "\(from.stopID)|\(from.sequence.map(String.init) ?? "")|\(from.time)|\(to.stopID)|\(to.sequence.map(String.init) ?? "")|\(to.time)"
    }
}

struct JourneyStopPresentation: Equatable {
    let active: Bool
    let endpoint: Bool
    let incomingActive: Bool
    let outgoingActive: Bool
}

struct JourneyTripRange: Equatable {
    let from: Int
    let to: Int

    func stop(_ index: Int) -> JourneyStopPresentation {
        JourneyStopPresentation(active: (from...to).contains(index), endpoint: index == from || index == to,
            incomingActive: index > from && index <= to, outgoingActive: index >= from && index < to)
    }

    static func resolve(stops: [SingleTripStopTime], segment: JourneyTripSegment?) -> Self? {
        guard let segment else { return nil }
        func find(_ endpoint: JourneyTripEndpoint, arrival: Bool) -> Int? {
            if let sequence = endpoint.sequence,
               let index = stops.firstIndex(where: { $0.stopID == endpoint.stopID && $0.gtfsStopSequence == sequence }) {
                return index
            }
            return stops.enumerated().compactMap { index, stop -> (Int, Double)? in
                guard stop.stopID == endpoint.stopID,
                      let time = (arrival ? stop.scheduledArrivalTimeUnixSeconds : stop.scheduledDepartureTimeUnixSeconds)
                        ?? stop.scheduledDepartureTimeUnixSeconds ?? stop.scheduledArrivalTimeUnixSeconds
                        ?? stop.interpolatedStoptimeUnixSeconds else { return nil }
                return (index, abs(Double(time) - Double(endpoint.time)))
            }.min { $0.1 < $1.1 }?.0
        }
        guard let from = find(segment.from, arrival: false), let to = find(segment.to, arrival: true),
              to >= from else { return nil }
        return Self(from: from, to: to)
    }
}

extension DirectionsLeg {
    var singleTripInfo: SingleTripSelection? {
        func present(_ value: String?) -> String? {
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
            return value
        }
        guard !street, let chateau = present(chateau), let tripID = present(tripId) else { return nil }
        var segment: JourneyTripSegment?
        if let fromID = present(from?.stopId), let toID = present(to?.stopId),
           let departure = directionsDate(departureEvent?.timetabledTime) ?? directionsDate(startTime),
           let arrival = directionsDate(arrivalEvent?.timetabledTime) ?? directionsDate(endTime) {
            segment = JourneyTripSegment(
                from: JourneyTripEndpoint(stopID: fromID, sequence: fromStopSequence, time: Int64(departure.timeIntervalSince1970)),
                to: JourneyTripEndpoint(stopID: toID, sequence: toStopSequence, time: Int64(arrival.timeIntervalSince1970)))
        }
        return SingleTripSelection(chateauID: chateau, tripID: tripID, routeID: present(routeId),
            startTime: present(tripStartTime), startDate: present(tripStartDate), vehicleID: nil, routeType: routeType,
            journeySegment: segment)
    }
}

extension DirectionsLeg {
    func applyingTripSnapshot(_ data: SingleTripDataResponse, update: SingleTripRealtimeUpdate?) -> Self {
        var result = self
        func nonBlank(_ raw: String?) -> String? {
            guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
            return raw
        }
        result.agencyId = nonBlank(agencyId) ?? data.agencyID
        result.agencyName = nonBlank(agencyName) ?? data.agencyName
        result.routeShortName = nonBlank(routeShortName) ?? data.routeShortName
        result.routeLongName = nonBlank(routeLongName) ?? data.routeLongName
        result.tripShortName = nonBlank(tripShortName) ?? data.tripShortName
        result.cancelled = data.isCancelled == true || data.deleted == true || cancelled == true
        guard let range = JourneyTripRange.resolve(stops: data.stopTimes, segment: singleTripInfo?.journeySegment) else { return result }

        let formatter = ISO8601DateFormatter()
        func iso(_ time: Int64?) -> String? {
            time.map { formatter.string(from: Date(timeIntervalSince1970: Double($0))) }
        }
        func refresh(_ stop: SingleTripStopTime) -> SingleTripStopTimeRefresh? {
            let matches = update?.stopTimes.filter {
                if let sequence = stop.gtfsStopSequence, let other = $0.gtfsStopSequence {
                    return sequence == other && ($0.stopID == nil || $0.stopID == stop.stopID)
                }
                return $0.stopID == stop.stopID && data.stopTimes.filter { $0.stopID == stop.stopID }.count == 1
            } ?? []
            return matches.count == 1 ? matches.first : nil
        }

        func event(_ current: DirectionsEventTime?, scheduled: Int64?, predicted: Int64?) -> DirectionsEventTime? {
            let baseline = iso(scheduled) ?? current?.timetabledTime
            let estimate = iso(predicted) ?? current?.estimatedTime
            guard baseline != nil || estimate != nil || current?.recordedAtTime != nil else { return current }
            return DirectionsEventTime(timetabledTime: baseline, estimatedTime: estimate, recordedAtTime: current?.recordedAtTime)
        }
        func platform(_ stop: SingleTripStopTime) -> String? {
            refresh(stop)?.realtimePlatformString ?? stop.realtimePlatformString
        }
        func skipped(_ stop: SingleTripStopTime) -> Bool {
            (refresh(stop)?.scheduleRelationship ?? stop.scheduleRelationship) == 1
        }
        let departure = data.stopTimes[range.from], arrival = data.stopTimes[range.to]
        result.serviceDeparture = event(departureEvent, scheduled: departure.scheduledDepartureTimeUnixSeconds,
            predicted: refresh(departure)?.realtimeDeparture?.time ?? departure.realtimeDeparture?.time)
        result.serviceArrival = event(arrivalEvent, scheduled: arrival.scheduledArrivalTimeUnixSeconds,
            predicted: refresh(arrival)?.realtimeArrival?.time ?? arrival.realtimeArrival?.time)
        result.fromPlatform = platform(departure) ?? fromPlatform
        result.toPlatform = platform(arrival) ?? toPlatform
        result.from?.estimatedQuay = platform(departure) ?? from?.estimatedQuay
        result.to?.estimatedQuay = platform(arrival) ?? to?.estimatedQuay
        result.from?.notServicedStop = skipped(departure) || from?.notServicedStop == true
        result.to?.notServicedStop = skipped(arrival) || to?.notServicedStop == true
        // Only consider calls within the passenger's segment. Ambiguous loops are matched
        // by scheduled time; never apply an update by repeated stop ID alone.
        let calls = data.stopTimes[range.from...range.to]
        result.intermediateStops = intermediateStops?.map { original in
            guard let id = original.stopId else { return original }
            let matches = calls.filter { $0.stopID == id }
            let call: SingleTripStopTime?
            if matches.count == 1 { call = matches.first }
            else if let reference = directionsDate(original.serviceDeparture?.timetabledTime ?? original.scheduledDeparture ?? original.scheduledArrival) {
                call = matches.compactMap { stop -> (SingleTripStopTime, Double)? in
                    guard let seconds = stop.scheduledDepartureTimeUnixSeconds ?? stop.scheduledArrivalTimeUnixSeconds else { return nil }
                    return (stop, abs(Double(seconds) - reference.timeIntervalSince1970))
                }.min { $0.1 < $1.1 }?.0
            } else { call = nil }
            guard let call else { return original }
            var stop = original
            stop.serviceArrival = event(original.serviceArrival, scheduled: call.scheduledArrivalTimeUnixSeconds,
                predicted: refresh(call)?.realtimeArrival?.time ?? call.realtimeArrival?.time)
            stop.serviceDeparture = event(original.serviceDeparture, scheduled: call.scheduledDepartureTimeUnixSeconds,
                predicted: refresh(call)?.realtimeDeparture?.time ?? call.realtimeDeparture?.time)
            stop.arrival = stop.serviceArrival?.effectiveTime ?? original.arrival
            stop.departure = stop.serviceDeparture?.effectiveTime ?? original.departure
            stop.estimatedQuay = platform(call) ?? original.estimatedQuay
            stop.notServicedStop = skipped(call) || original.notServicedStop == true
            return stop
        }
        return result
    }
}
