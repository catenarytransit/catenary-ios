import Combine
import CoreLocation
import Foundation
import SwiftUI
import UserNotifications

/// A single journey selected for active guidance. It is independent of search results
/// and never changes the planner's history when opened from a notification.
struct TrackedJourney: Codable, Sendable {
    var snapshot: TripPlannerModel.SavedDirectionsJourney
    var startedAt: Date
}

@MainActor
final class ActiveJourneyStore: ObservableObject {
    static let shared = ActiveJourneyStore()

    @Published private(set) var active: TrackedJourney?
    struct NotificationTarget: Equatable {
        let journeyID: String?
        let nonce = UUID()
    }
    @Published var pendingNotification: NotificationTarget?
    @Published private(set) var liveItinerary: DirectionsItinerary?
    @Published private(set) var guidanceVisible = false
    private let live = JourneyLivePresentation()
    private var liveSubscription: AnyCancellable?
    private let activity = JourneyActivityCoordinator()
    private var orphanCleanupDone = false
    @Published var switchCandidate: TripPlannerModel.SavedDirectionsJourney?
    private let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("active-journey.json")

    private init() {
        liveSubscription = live.$itinerary.sink { [weak self] itinerary in
            self?.liveItinerary = itinerary
        }
        if let data = try? Data(contentsOf: url),
           let stored = try? JSONDecoder().decode(TrackedJourney.self, from: data),
           !stored.snapshot.itinerary.legs.isEmpty {
            active = stored
        }
    }

    func start(_ snapshot: TripPlannerModel.SavedDirectionsJourney) {
        guard !snapshot.itinerary.legs.isEmpty else { return }
        if let active, active.snapshot.itinerary.identity != snapshot.itinerary.identity {
            switchCandidate = snapshot
            return
        }
        install(snapshot)
    }

    func confirmSwitch() {
        guard let snapshot = switchCandidate else { return }
        switchCandidate = nil
        install(snapshot)
    }

    private func install(_ snapshot: TripPlannerModel.SavedDirectionsJourney) {
        liveItinerary = nil
        active = TrackedJourney(snapshot: snapshot, startedAt: Date())
        guidanceVisible = false
        persist()
        JourneyNotifications.shared.requestPermissionForJourney()
        JourneyNotifications.shared.syncSoon()
    }

    func end(expectedIdentity: String? = nil) {
        if let expectedIdentity, active?.snapshot.itinerary.identity != expectedIdentity { return }
        active = nil
        liveItinerary = nil
        guidanceVisible = false
        activity.finish()
        switchCandidate = nil
        persist()
        JourneyNotifications.shared.syncSoon()
    }

    func visible(_ base: DirectionsItinerary) -> DirectionsItinerary {
        guard let liveItinerary, liveItinerary.identity == base.identity else { return base }
        return liveItinerary
    }

    func observeJourney() async {
        await live.observe(active?.snapshot.itinerary, allowPast: true)
    }

    func refresh(position: CLLocationCoordinate2D?, now: Date = Date()) {
        guard let active else {
            if !orphanCleanupDone { activity.finish(); orphanCleanupDone = true }
            if guidanceVisible { guidanceVisible = false }
            return
        }
        let journey = visible(active.snapshot.itinerary)
        let start = journey.legs.first?.progressDeparture ?? directionsDate(journey.startTime)
        let origin = active.snapshot.origin?.coordinate ?? journey.legs.first?.from?.location?.coordinate
        let destination = active.snapshot.destination?.coordinate ?? journey.legs.last?.to?.location?.coordinate
        func distance(_ point: CLLocationCoordinate2D?) -> Double? {
            guard let position, let point, CLLocationCoordinate2DIsValid(point), CLLocationCoordinate2DIsValid(position) else { return nil }
            return CLLocation(latitude: position.latitude, longitude: position.longitude)
                .distance(from: CLLocation(latitude: point.latitude, longitude: point.longitude))
        }
        if journeyHasArrived(expectedArrival: journey.estimatedJourneyEnd, now: now,
                             distanceMeters: distance(destination), hasPosition: position != nil) {
            end(expectedIdentity: active.snapshot.itinerary.identity)
            return
        }
        let show = journeyShouldShow(start: start, now: now, distanceMeters: distance(origin))
        if guidanceVisible != show { guidanceVisible = show }
        activity.reconcile(active: active, itinerary: journey, position: position, now: now)
    }

    private func persist() {
        if let active {
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                try JSONEncoder().encode(active).write(to: url, options: .atomic)
            } catch {
                NSLog("Unable to persist active journey: %@", error.localizedDescription)
            }
        } else {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

enum ActiveJourneyStage {
    case boarding(DirectionsLeg, Int, Bool)
    case riding(DirectionsLeg, Int)
    case finalStreet(Bool, Double?)
    case arriving(String)

    static func evaluate(
        _ snapshot: TripPlannerModel.SavedDirectionsJourney,
        now: Date,
        userCoordinate: CLLocationCoordinate2D?,
        itinerary: DirectionsItinerary? = nil
    ) -> ActiveJourneyStage {
        let journey = itinerary ?? snapshot.itinerary
        let legs = journey.legs
        let nextIndex = legs.firstIndex {
            guard let arrival = directionsDate($0.arrivalCurrentTime ?? $0.endTime) else { return true }
            return now < arrival
        }
        guard let current = nextIndex else {
            // Late alighting can shift the final access/egress leg beyond its original time.
            if let last = legs.last, last.street, let end = journey.estimatedJourneyEnd, now < end {
                let endpoint = snapshot.destination?.coordinate ?? last.to?.location?.coordinate
                let meters = userCoordinate.flatMap { user in endpoint.map { point in
                    CLLocation(latitude: user.latitude, longitude: user.longitude)
                        .distance(from: CLLocation(latitude: point.latitude, longitude: point.longitude))
                } }
                return .finalStreet(last.mode.uppercased() != "WALK", meters)
            }
            return .arriving(snapshot.destination?.name ?? legs.last?.to?.name ?? "")
        }
        let leg = legs[current]
        func remaining(_ raw: String?) -> Int {
            guard let at = directionsDate(raw) else { return 0 }
            return max(0, Int(ceil(at.timeIntervalSince(now) / 60)))
        }
        if leg.street {
            if let next = legs.dropFirst(current + 1).first(where: { !$0.street }) {
                return .boarding(next, remaining(next.departureCurrentTime), current > 0)
            }
            let endpoint = snapshot.destination?.coordinate ?? legs.last?.to?.location?.coordinate
            let meters: Double?
            if let userCoordinate, let endpoint {
                meters = CLLocation(latitude: userCoordinate.latitude, longitude: userCoordinate.longitude)
                    .distance(from: CLLocation(latitude: endpoint.latitude, longitude: endpoint.longitude))
            } else {
                meters = nil
            }
            return .finalStreet(leg.mode.uppercased() != "WALK", meters)
        }
        let departure = directionsDate(leg.departureCurrentTime)
        if let departure, now >= departure {
            return .riding(leg, remaining(leg.arrivalCurrentTime))
        }
        return .boarding(leg, remaining(leg.departureCurrentTime), current > 0)
    }

    static func shouldShow(
        _ active: TrackedJourney,
        now: Date,
        userCoordinate: CLLocationCoordinate2D?
    ) -> Bool {
        guard let start = directionsDate(active.snapshot.itinerary.startTime) else { return false }
        if now >= start { return true }
        guard start.timeIntervalSince(now) <= 3 * 3600,
              let userCoordinate,
              let origin = active.snapshot.origin?.coordinate
                ?? active.snapshot.itinerary.legs.first?.from?.location?.coordinate else { return false }
        return CLLocation(latitude: userCoordinate.latitude, longitude: userCoordinate.longitude)
            .distance(from: CLLocation(latitude: origin.latitude, longitude: origin.longitude)) <= 5_000
    }

    /// Estimates leg completion from the timetable, without background GPS access.
    static func legProgress(_ itinerary: DirectionsItinerary, now: Date) -> (Int, Int, Int)? {
        let legs = itinerary.legs
        guard !legs.isEmpty else { return nil }
        let current = legs.firstIndex {
            guard let arrival = directionsDate($0.arrivalCurrentTime ?? $0.endTime) else { return true }
            return now < arrival
        } ?? (legs.count - 1)
        let leg = legs[current]
        let start = directionsDate(leg.departureCurrentTime) ?? directionsDate(leg.startTime)
        let end = directionsDate(leg.arrivalCurrentTime) ?? directionsDate(leg.endTime)
        guard let start, let end, end > start else { return (current + 1, legs.count, 0) }
        let fraction = now.timeIntervalSince(start) / end.timeIntervalSince(start)
        return (current + 1, legs.count, max(0, min(100, Int((fraction * 100).rounded()))))
    }
}

struct ActiveJourneyBar: View {
    let active: TrackedJourney
    let itinerary: DirectionsItinerary
    let location: CLLocationCoordinate2D?
    let open: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            Button(action: open) {
                    HStack(spacing: 6) {
                        guidance(ActiveJourneyStage.evaluate(active.snapshot, now: context.date, userCoordinate: location, itinerary: itinerary))
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 42)
                    .padding(.horizontal, 12)
                    .background(.black)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("journey.active.bar")
        }
    }

    @ViewBuilder private func guidance(_ stage: ActiveJourneyStage) -> some View {
        switch stage {
        case let .boarding(leg, minutes, transfer):
            let marker = "__CATENARY_SERVICE__"
            let clock = directionsClock(leg.departureCurrentTime, timezone: leg.from?.timezone)
            let sentence = transfer
                ? JourneyL10n.format("journey_tracking_transfer", "Next from %@: %@ at %@ in %lld min", leg.from?.name ?? "", marker, clock, Int64(minutes))
                : JourneyL10n.format("journey_tracking_departing", "%@ – departing at %@ in %lld min", marker, clock, Int64(minutes))
            let pieces = sentence.components(separatedBy: marker)
            HStack(spacing: 4) {
                if let first = pieces.first, !first.isEmpty { Text(first) }
                if !leg.railShowsRouteName {
                    Text(leg.displayTrainNumber ?? leg.mode).bold()
                } else {
                    leg.routeBadge(compact: true)
                }
                if pieces.count > 1 { Text(pieces[1]) }
                if let platform = [leg.from?.estimatedQuay, leg.fromPlatform, leg.from?.plannedQuay, leg.from?.platformCode, leg.from?.platform].compactMap({ $0 }).first(where: { !$0.isEmpty }) {
                    Text(JourneyL10n.format("journey_tracking_platform", "Platform %@", platform))
                }
            }
        case let .riding(leg, minutes):
            Text(JourneyL10n.format("journey_tracking_alight", "Alight at %@ in %lld min", leg.to?.name ?? "", Int64(minutes)))
        case let .finalStreet(cycling, remaining):
            Image(systemName: cycling ? "bicycle" : "figure.walk")
            Text(JourneyL10n.format("journey_tracking_remaining", "%@ remaining",
                remaining.map { directionsFormattedDistance($0) } ?? JourneyL10n.string("directions_distance_unavailable", "Distance unavailable")))
        case let .arriving(destination):
            Text(JourneyL10n.format("journey_tracking_arriving", "Arriving at %@", destination))
        }
    }
}
