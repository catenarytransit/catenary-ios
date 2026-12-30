import ActivityKit
import WidgetKit
import SwiftUI

private let activeJourneyURL = URL(string: "https://maps.catenarymaps.org/journey/active")!

struct Catenary_WidgetKitLiveActivity: Widget {
    /// On iOS 18+ also offers the `.small` family (Apple Watch Smart Stack, CarPlay). The two branches
    /// return different types, which an opaque result allows behind `#available` (SE-0360).
    var body: some WidgetConfiguration {
        if #available(iOS 18.0, *) {
            return ActivityConfiguration(for: JourneyActivityAttributes.self) { context in
                JourneyFamilyView(attributes: context.attributes, state: context.state)
            } dynamicIsland: { context in
                journeyDynamicIsland(context)
            }
            .supplementalActivityFamilies([.small])
        } else {
            return ActivityConfiguration(for: JourneyActivityAttributes.self) { context in
                JourneyLockScreenView(attributes: context.attributes, state: context.state)
            } dynamicIsland: { context in
                journeyDynamicIsland(context)
            }
        }
    }
}

/// Picks the layout for the family the system is rendering.
@available(iOS 18.0, *)
private struct JourneyFamilyView: View {
    @Environment(\.activityFamily) private var family
    let attributes: JourneyActivityAttributes
    let state: JourneyActivityAttributes.ContentState

    var body: some View {
        switch family {
        case .small: JourneySmallView(state: state)
        default: JourneyLockScreenView(attributes: attributes, state: state)
        }
    }
}

struct JourneyLockScreenView: View {
    let attributes: JourneyActivityAttributes
    let state: JourneyActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                JourneyModeIcon(state: state).font(.headline)
                Text(state.service.isEmpty ? "Catenary" : state.service)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                JourneyCountdown(state: state)
                    .font(.title2.monospacedDigit())
            }
            Text(state.guidance).font(.subheadline)
            if let platform = state.platform { Text("Plt. " + platform).font(.caption) }
            JourneyProgressView(state: state)
            HStack {
                Text(attributes.origin).lineLimit(1)
                Spacer()
                Text(attributes.destination).lineLimit(1)
            }.font(.caption)
        }
        .padding()
        .widgetURL(activeJourneyURL)
    }
}

/// Small family (Watch Smart Stack, CarPlay): about two lines of text and a slim bar.
struct JourneySmallView: View {
    let state: JourneyActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                JourneyModeIcon(state: state)
                Text(state.service.isEmpty ? "Catenary" : state.service)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                JourneyCountdown(state: state)
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .multilineTextAlignment(.trailing)
            }
            .font(.headline)
            // Live Activities can't scroll (they're static snapshots), so long text first shrinks,
            // then loses its middle. The platform stays whole on the right.
            HStack(spacing: 4) {
                Text(state.guidance)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .truncationMode(.middle)
                if let platform = state.platform {
                    Spacer(minLength: 0)
                    Text("Plt. " + platform)
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            JourneyProgressView(state: state, compact: true)
        }
        .padding(8)
        .widgetURL(activeJourneyURL)
    }
}

private func journeyDynamicIsland(_ context: ActivityViewContext<JourneyActivityAttributes>) -> DynamicIsland {
    DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
            HStack(spacing: 4) {
                JourneyModeIcon(state: context.state)
                Text(context.state.service).lineLimit(1)
            }.padding(8)
        }
        DynamicIslandExpandedRegion(.trailing) {
            JourneyCountdown(state: context.state).monospacedDigit().multilineTextAlignment(.trailing).padding(8)
        }
        DynamicIslandExpandedRegion(.bottom) {
            VStack(alignment: .leading) {
                Text(context.state.guidance).lineLimit(2)
                if let platform = context.state.platform { Text("Plt. " + platform).font(.caption) }
                JourneyProgressView(state: context.state)
            }.padding(.horizontal, 8)
        }
    } compactLeading: {
        // Inset from the rounded edge, matching system compact views.
        JourneyModeIcon(state: context.state)
            .padding(.leading, 6)
    } compactTrailing: {
        JourneyCountdown(state: context.state).monospacedDigit()
            .minimumScaleFactor(0.6)
            .lineLimit(1)
            .frame(maxWidth: 52).multilineTextAlignment(.trailing)
    } minimal: {
        JourneyModeIcon(state: context.state)
    }
    .widgetURL(activeJourneyURL)
}

private struct JourneyModeIcon: View {
    let state: JourneyActivityAttributes.ContentState
    var body: some View { (state.mode ?? .tram).image }
}

/// Whole-journey bar when the app sent one; otherwise the per-leg system timer bar, which also
/// covers activities started by builds that predate `journey`.
private struct JourneyProgressView: View {
    let state: JourneyActivityAttributes.ContentState
    var compact = false

    var body: some View {
        if let journey = state.journey, !journey.parts.isEmpty {
            if compact {
                SegmentedProgressBar(progress: journey, trackerSize: 16, segmentHeight: 4, pointSize: 6)
            } else {
                SegmentedProgressBar(progress: journey)
            }
        } else if let start = state.progressStart, let end = state.progressEnd, start < end {
            ProgressView(timerInterval: start...end, countsDown: false)
        }
    }
}

private struct JourneyCountdown: View {
    let state: JourneyActivityAttributes.ContentState

    var body: some View {
        if let start = state.countdownStart, let end = state.countdownEnd, start < end {
            Text(timerInterval: start...end, countsDown: true)
        } else {
            Image(systemName: "location.fill")
        }
    }
}

#if DEBUG
extension JourneyActivityAttributes {
    fileprivate static var preview: JourneyActivityAttributes {
        JourneyActivityAttributes(journeyID: "preview", origin: "Zürich HB", destination: "Bern, Bundesplatz")
    }
}

extension JourneyActivityAttributes.ContentState {
    /// Walk → IC 8 → bus, used by most of the stage examples below.
    private static let zurichBern: [JourneyProgress.Part] = parts([
        ("8E8E93", .walk), ("EB0000", .train), ("2E8B57", .bus),
    ])

    /// Points around a list of (colour, mode) legs.
    private static func parts(_ legs: [(String, JourneyMode)]) -> [JourneyProgress.Part] {
        var result: [JourneyProgress.Part] = [.point(kind: .origin)]
        for (index, leg) in legs.enumerated() {
            result.append(.segment(color: leg.0, mode: leg.1))
            result.append(.point(kind: index == legs.count - 1 ? .destination : .transfer))
        }
        return result
    }

    private static func minutes(_ value: Double) -> (Date, Date) {
        (.now, .now.addingTimeInterval(value * 60))
    }

    /// Just started: walking to the first stop.
    fileprivate static var walkingToStop: Self {
        let (start, end) = minutes(6)
        return Self(guidance: "Departure: Zürich HB", service: "IC 8", platform: "Platform 31",
                    countdownStart: start, countdownEnd: end, mode: .train,
                    journey: JourneyProgress(currentProgress: 0.1, tracker: .walk, parts: zurichBern))
    }

    /// At the station, waiting to board.
    fileprivate static var boarding: Self {
        let (start, end) = minutes(2)
        return Self(guidance: "Departure: Zürich HB", service: "IC 8", platform: "Platform 31",
                    countdownStart: start, countdownEnd: end, mode: .train,
                    journey: JourneyProgress(currentProgress: 1.0 / 3, tracker: .train, parts: zurichBern))
    }

    fileprivate static var riding: Self {
        let (start, end) = minutes(23)
        return Self(guidance: "Arrival: Bern", service: "IC 8", platform: "Platform 7",
                    countdownStart: start, countdownEnd: end, mode: .train,
                    journey: JourneyProgress(currentProgress: 0.5, tracker: .train, parts: zurichBern))
    }

    /// Changing from the train to the bus.
    fileprivate static var transfer: Self {
        let (start, end) = minutes(4)
        return Self(guidance: "Departure: Bern, Bahnhof", service: "10", platform: "Stand C",
                    countdownStart: start, countdownEnd: end, mode: .bus,
                    journey: JourneyProgress(currentProgress: 2.0 / 3, tracker: .bus, parts: zurichBern))
    }

    fileprivate static var lastLeg: Self {
        let (start, end) = minutes(7)
        return Self(guidance: "Arrival: Bern, Bundesplatz", service: "10",
                    countdownStart: start, countdownEnd: end, mode: .bus,
                    journey: JourneyProgress(currentProgress: 0.85, tracker: .bus, parts: zurichBern))
    }

    /// Journey finished: no countdown, everything filled.
    fileprivate static var arriving: Self {
        Self(guidance: "Arriving at Bern, Bundesplatz", service: "", mode: .walk,
             journey: JourneyProgress(currentProgress: 1, tracker: .walk, parts: zurichBern))
    }

    /// Every custom symbol in one trip: tram → metro → trolleybus → train, with walks between.
    fileprivate static var allModes: Self {
        let (start, end) = minutes(11)
        return Self(guidance: "Arrival: Lausanne-Flon", service: "M2", platform: "Quai 1",
                    countdownStart: start, countdownEnd: end, mode: .metro,
                    journey: JourneyProgress(currentProgress: 0.35, tracker: .metro, parts: parts([
                        ("0079C2", .tram), ("8E8E93", .walk), ("E2001A", .metro), ("8E8E93", .walk),
                        ("F39200", .trolleyBus), ("EB0000", .train),
                    ])))
    }

    /// Long trip with many changes, to check the bar stays readable when segments get narrow.
    fileprivate static var manyLegs: Self {
        let (start, end) = minutes(42)
        return Self(guidance: "Arrival: Brig", service: "IR 90", mode: .train,
                    journey: JourneyProgress(currentProgress: 0.55, tracker: .train, parts: parts([
                        ("8E8E93", .walk), ("2E8B57", .bus), ("EB0000", .train), ("8E8E93", .walk),
                        ("EB0000", .train), ("004B8D", .ferry), ("EB0000", .train), ("F39200", .bus),
                        ("8E8E93", .walk),
                    ])))
            .with(countdown: (start, end))
    }

    /// Edge cases: a white route colour (tracker icon on the white tracker circle), a bad hex value
    /// (falls back to the accent colour), and a single-leg trip.
    fileprivate static var awkwardColours: Self {
        let (start, end) = minutes(9)
        return Self(guidance: "Arrival: Uetliberg", service: "S10", mode: .train,
                    journey: JourneyProgress(currentProgress: 0.6, tracker: .train, parts: parts([
                        ("FFFFFF", .train), ("not-a-colour", .bus),
                    ])))
            .with(countdown: (start, end))
    }

    fileprivate static var singleLeg: Self {
        let (start, end) = minutes(14)
        return Self(guidance: "Arrival: Paradeplatz", service: "11", mode: .tram,
                    journey: JourneyProgress(currentProgress: 0.25, tracker: .tram, parts: parts([("0079C2", .tram)])))
            .with(countdown: (start, end))
    }

    /// No `journey`/`mode`, as sent by builds before the segmented bar: falls back to the timer bar.
    /// Long service and stop names, to check shrinking and middle truncation in tight layouts.
    fileprivate static var longNames: Self {
        let (start, end) = minutes(17)
        return Self(guidance: "Departure: Genève-Aéroport, Gare routière (quai des bus internationaux)",
                    service: "InterRegio 90 Genève-Aéroport – Brig", platform: "12AB",
                    countdownStart: start, countdownEnd: end, mode: .train,
                    journey: JourneyProgress(currentProgress: 0.2, tracker: .walk, parts: zurichBern))
    }

    fileprivate static var legacy: Self {
        let (start, end) = minutes(18)
        return Self(guidance: "Arrival: Bern", service: "IC 8", platform: "Platform 7",
                    countdownStart: start, countdownEnd: end,
                    progressStart: .now.addingTimeInterval(-20 * 60), progressEnd: end)
    }

    private func with(countdown: (Date, Date)) -> Self {
        var copy = self
        copy.countdownStart = countdown.0
        copy.countdownEnd = countdown.1
        return copy
    }
}

@available(iOS 17.0, *)
#Preview("Lock Screen", as: .content, using: JourneyActivityAttributes.preview) {
    Catenary_WidgetKitLiveActivity()
} contentStates: {
    JourneyActivityAttributes.ContentState.walkingToStop
    JourneyActivityAttributes.ContentState.boarding
    JourneyActivityAttributes.ContentState.riding
    JourneyActivityAttributes.ContentState.transfer
    JourneyActivityAttributes.ContentState.lastLeg
    JourneyActivityAttributes.ContentState.arriving
    JourneyActivityAttributes.ContentState.allModes
    JourneyActivityAttributes.ContentState.manyLegs
    JourneyActivityAttributes.ContentState.awkwardColours
    JourneyActivityAttributes.ContentState.singleLeg
    JourneyActivityAttributes.ContentState.legacy
}

@available(iOS 17.0, *)
#Preview("Dynamic Island expanded", as: .dynamicIsland(.expanded), using: JourneyActivityAttributes.preview) {
    Catenary_WidgetKitLiveActivity()
} contentStates: {
    JourneyActivityAttributes.ContentState.riding
    JourneyActivityAttributes.ContentState.transfer
    JourneyActivityAttributes.ContentState.allModes
    JourneyActivityAttributes.ContentState.manyLegs
}

@available(iOS 17.0, *)
#Preview("Dynamic Island compact", as: .dynamicIsland(.compact), using: JourneyActivityAttributes.preview) {
    Catenary_WidgetKitLiveActivity()
} contentStates: {
    JourneyActivityAttributes.ContentState.walkingToStop
    JourneyActivityAttributes.ContentState.riding
    JourneyActivityAttributes.ContentState.transfer
    JourneyActivityAttributes.ContentState.singleLeg
}

@available(iOS 17.0, *)
#Preview("Dynamic Island minimal", as: .dynamicIsland(.minimal), using: JourneyActivityAttributes.preview) {
    Catenary_WidgetKitLiveActivity()
} contentStates: {
    JourneyActivityAttributes.ContentState.riding
    JourneyActivityAttributes.ContentState.transfer
    JourneyActivityAttributes.ContentState.allModes
}
#Preview("Small family (Smart Stack)") {
    VStack(spacing: 12) {
        ForEach([
            JourneyActivityAttributes.ContentState.walkingToStop,
            .riding,
            .transfer,
            .manyLegs,
            .arriving,
            .longNames,
        ], id: \.self) { state in
            JourneySmallView(state: state)
                .frame(width: 170, height: 76)
                .background(Color.black, in: RoundedRectangle(cornerRadius: 16))
                .foregroundStyle(.white)
                .environment(\.colorScheme, .dark)
        }
    }
    .padding()
}
#endif
