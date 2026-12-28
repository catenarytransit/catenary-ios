import ActivityKit
import WidgetKit
import SwiftUI

struct Catenary_WidgetKitLiveActivity: Widget {
    private let url = URL(string: "https://maps.catenarymaps.org/journey/active")!

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: JourneyActivityAttributes.self) { context in
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(context.state.service.isEmpty ? "Catenary" : context.state.service)
                        .font(.headline)
                    Spacer()
                    countdown(context.state)
                        .font(.title2.monospacedDigit())
                }
                Text(context.state.guidance).font(.subheadline)
                if let platform = context.state.platform { Text(platform).font(.caption) }
                if let start = context.state.progressStart, let end = context.state.progressEnd, start < end {
                    ProgressView(timerInterval: start...end, countsDown: false)
                }
                HStack {
                    Text(context.attributes.origin).lineLimit(1)
                    Spacer()
                    Text(context.attributes.destination).lineLimit(1)
                }.font(.caption)
            }
            .padding()
            .activityBackgroundTint(.black)
            .foregroundStyle(.white)
            .activitySystemActionForegroundColor(.white)
            .widgetURL(url)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "tram.fill")
                    Text(context.state.service).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) { countdown(context.state).monospacedDigit() }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading) {
                        Text(context.state.guidance).lineLimit(2)
                        if let platform = context.state.platform { Text(platform).font(.caption) }
                        if let start = context.state.progressStart, let end = context.state.progressEnd, start < end {
                            ProgressView(timerInterval: start...end, countsDown: false)
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: "tram.fill")
            } compactTrailing: {
                countdown(context.state).monospacedDigit().frame(maxWidth: 52)
            } minimal: {
                Image(systemName: "tram.fill")
            }
            .widgetURL(url)
        }
    }

    @ViewBuilder private func countdown(_ state: JourneyActivityAttributes.ContentState) -> some View {
        if let start = state.countdownStart, let end = state.countdownEnd, start < end {
            Text(timerInterval: start...end, countsDown: true)
        } else {
            Image(systemName: "location.fill")
        }
    }
}
