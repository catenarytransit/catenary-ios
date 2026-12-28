import ActivityKit
import CoreLocation
import Foundation

/// ActivityKit is a presentation of the persisted journey, never its source of truth.
/// Timers are rendered by the system; the app updates content while it can execute.
@MainActor
final class JourneyActivityCoordinator {
    private var current: Activity<JourneyActivityAttributes>?
    private var lastState: JourneyActivityAttributes.ContentState?
    private var operation: Task<Void, Never>?
    private var dismissedJourneyID: String?

    func reconcile(active: TrackedJourney, itinerary: DirectionsItinerary,
                   position: CLLocationCoordinate2D?, now: Date) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let id = JourneyNotifications.stableID(active.snapshot.itinerary)
        if current?.activityState == .ended || current?.activityState == .dismissed { dismissedJourneyID = current?.attributes.journeyID; current = nil }
        guard dismissedJourneyID != id else { return }
        if current?.attributes.journeyID != id {
            operation?.cancel()
            lastState = nil
            current = Activity<JourneyActivityAttributes>.activities.first {
                $0.attributes.journeyID == id && $0.activityState != .ended && $0.activityState != .dismissed
            }
            for old in Activity<JourneyActivityAttributes>.activities where old.attributes.journeyID != id {
                Task { await old.end(nil, dismissalPolicy: .immediate) }
            }
        }
        let stage = ActiveJourneyStage.evaluate(active.snapshot, now: now, userCoordinate: position, itinerary: itinerary)
        var state = JourneyActivityAttributes.ContentState(guidance: "", service: "")
        func countdown(_ event: Date?) {
            // A fixed interval allows WidgetKit to tick without waking the application.
            guard let event, event > now else { return }
            state.countdownStart = min(now, event.addingTimeInterval(-86400))
            state.countdownEnd = event
        }
        switch stage {
        case let .boarding(leg, _, _):
            let stop = leg.from?.name ?? ""
            state.guidance = JourneyL10n.string("directions_departure", "Departure") + ": " + stop
            state.service = leg.railShowsRouteName ? leg.label : leg.displayTrainNumber ?? leg.mode
            state.platform = [leg.from?.estimatedQuay, leg.fromPlatform, leg.from?.plannedQuay, leg.from?.platformCode, leg.from?.platform]
                .compactMap { $0 }.first { !$0.isEmpty }
            countdown(leg.progressDeparture)
        case let .riding(leg, _):
            state.guidance = JourneyL10n.string("directions_arrival", "Arrival") + ": " + (leg.to?.name ?? "")
            state.service = leg.railShowsRouteName ? leg.label : leg.displayTrainNumber ?? leg.mode
            countdown(leg.progressArrival)
            if let start = leg.progressDeparture, let end = leg.progressArrival, start < end {
                state.progressStart = start; state.progressEnd = end
            }
        case let .finalStreet(cycling, _):
            state.guidance = JourneyL10n.string(cycling ? "journey_tracking_cycle" : "journey_tracking_walk", cycling ? "Cycle" : "Walk")
            countdown(itinerary.estimatedJourneyEnd)
        case let .arriving(destination):
            state.guidance = JourneyL10n.format("journey_tracking_arriving", "Arriving at %@", destination)
        }
        let content = ActivityContent(state: state, staleDate: itinerary.estimatedJourneyEnd?.addingTimeInterval(900))
        if current == nil {
            let attributes = JourneyActivityAttributes(journeyID: id,
                origin: active.snapshot.origin?.name ?? itinerary.legs.first?.from?.name ?? "",
                destination: active.snapshot.destination?.name ?? itinerary.legs.last?.to?.name ?? "")
            do {
                current = try Activity.request(attributes: attributes, content: content, pushType: nil)
                lastState = state
            } catch {
                // Activity authorization or availability must never interrupt tracking.
                return
            }
        } else if state != lastState, let current {
            lastState = state
            operation?.cancel()
            operation = Task {
                guard !Task.isCancelled else { return }
                await current.update(content)
            }
        }
    }

    func finish() {
        operation?.cancel()
        let activities = Activity<JourneyActivityAttributes>.activities
        current = nil
        dismissedJourneyID = nil
        lastState = nil
        for item in activities { Task { await item.end(nil, dismissalPolicy: .immediate) } }
    }
}
