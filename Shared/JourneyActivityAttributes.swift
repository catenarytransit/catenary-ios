import ActivityKit
import Foundation

/// Compiled into both the app and the WidgetKit extension (the `Shared` folder belongs to both targets).
struct JourneyActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var guidance: String
        var service: String
        var platform: String? = nil
        var countdownStart: Date? = nil
        var countdownEnd: Date? = nil
        var progressStart: Date? = nil
        var progressEnd: Date? = nil
        /// Mode of the leg the guidance refers to. Optional so activities started by an older build still decode.
        var mode: JourneyMode? = nil
        /// Whole-journey overview drawn as a segmented bar. Optional for the same reason.
        var journey: JourneyProgress? = nil
    }
    let journeyID: String
    let origin: String
    let destination: String
}

/// The whole journey as a row of parts: a point at each stop where the rider changes, a segment per leg.
/// ActivityKit caps the encoded state at 4 KB, so keep this compact.
struct JourneyProgress: Codable, Hashable {
    /// 0...1 along `parts`, where every part takes an equal share of the bar.
    var currentProgress: Double
    /// Shown on the moving tracker.
    var tracker: JourneyMode
    var parts: [Part]

    enum Part: Codable, Hashable {
        /// One leg. `color` is a 6-digit hex route colour without `#`.
        case segment(color: String, mode: JourneyMode)
        /// Origin, transfer or destination.
        case point(kind: PointKind)
    }

    enum PointKind: String, Codable, Hashable {
        case origin, transfer, destination
    }
}
