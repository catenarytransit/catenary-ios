import ActivityKit
import Foundation

/// Compile this source in both the app and the WidgetKit extension.
struct JourneyActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var guidance: String
        var service: String
        var platform: String? = nil
        var countdownStart: Date? = nil
        var countdownEnd: Date? = nil
        var progressStart: Date? = nil
        var progressEnd: Date? = nil
    }
    let journeyID: String
    let origin: String
    let destination: String
}
