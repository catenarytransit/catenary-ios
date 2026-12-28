import Foundation

/// The same arrival guard as Compose; a valid position away from the destination
/// never ends tracking merely because the timetable has elapsed.
func journeyHasArrived(expectedArrival: Date?, now: Date, distanceMeters: Double?, hasPosition: Bool) -> Bool {
    guard let expectedArrival, now >= expectedArrival.addingTimeInterval(-180) else { return false }
    if !hasPosition { return now >= expectedArrival.addingTimeInterval(900) }
    return distanceMeters.map { $0.isFinite && $0 >= 0 && $0 <= 75 } ?? false
}

func journeyShouldShow(start: Date?, now: Date, distanceMeters: Double?) -> Bool {
    guard let start else { return false }
    if now >= start { return true }
    return start.timeIntervalSince(now) <= 10800 && (distanceMeters.map { $0.isFinite && $0 >= 0 && $0 <= 5000 } ?? false)
}
