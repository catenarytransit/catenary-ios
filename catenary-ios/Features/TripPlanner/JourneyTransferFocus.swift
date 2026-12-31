import Foundation

struct JourneyTransferFocus: Equatable {
    let legs: [DirectionsLeg]
    let arrival: DirectionsLeg
    let departure: DirectionsLeg

    var samePlatform: Bool {
        guard let a = arrival.to, let b = departure.from else { return false }
        let ap = (a.estimatedQuay ?? arrival.toPlatform ?? a.plannedQuay ?? a.platform ?? a.platformCode)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let bp = (b.estimatedQuay ?? departure.fromPlatform ?? b.plannedQuay ?? b.platform ?? b.platformCode)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let sameStop = arrival.chateau?.isEmpty == false && arrival.chateau == departure.chateau
            && a.stopId?.isEmpty == false && a.stopId == b.stopId
        let sameCoordinates = a.location != nil && a.lat == b.lat && a.lon == b.lon
        let aQuay = ap.flatMap { $0.isEmpty ? nil : $0 }
        let bQuay = bp.flatMap { $0.isEmpty ? nil : $0 }
        return (sameStop || sameCoordinates) && ((aQuay != nil && aQuay == bQuay)
            || (sameStop && sameCoordinates && aQuay == nil && bQuay == nil))
    }

    var distanceMeters: Double? {
        guard !samePlatform else { return nil }
        let distances = legs.compactMap(directionsDistance)
        return distances.count == legs.count ? distances.reduce(0, +) : nil
    }

    var points: [DirectionsCoordinate] {
        let endpoints = [legs.first?.from?.location, legs.last?.to?.location,
            arrival.to?.location, departure.from?.location].compactMap { $0 }
        return legs.flatMap(directionsCoordinates) + endpoints.map { DirectionsCoordinate(lat: $0.lat, lon: $0.lon) }
    }
}

extension DirectionsItinerary {
    func transferFocus(at detailIndex: Int) -> JourneyTransferFocus? {
        var groups: [[DirectionsLeg]] = []
        for leg in legs {
            if let previous = groups.last?.last, previous.street && leg.street && previous.mode == leg.mode {
                groups[groups.count - 1].append(leg)
            } else { groups.append([leg]) }
        }
        guard groups.indices.contains(detailIndex), groups[detailIndex].allSatisfy({ $0.mode.uppercased() == "WALK" }),
              let arrival = groups.prefix(detailIndex).flatMap({ $0 }).last(where: { !$0.street }),
              let departure = groups.dropFirst(detailIndex + 1).flatMap({ $0 }).first(where: { !$0.street }) else { return nil }
        return JourneyTransferFocus(legs: groups[detailIndex], arrival: arrival, departure: departure)
    }
}
