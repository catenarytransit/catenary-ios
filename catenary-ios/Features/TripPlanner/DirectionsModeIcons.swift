import SwiftUI

extension DirectionsLeg {
    var journeyMode: JourneyMode { JourneyMode(mode: mode, routeType: routeType) }
}

/// SBB-style custom symbols (Shared.xcassets) for bus/trolleybus/metro/tram/train;
/// walk, bike, ferry and unknown modes keep their SF Symbol.
struct LegModeIcon: View {
    let leg: DirectionsLeg
    var preview = false
    var body: some View {
        let mode = leg.journeyMode
        if mode.customSymbol != nil {
            // The glyphs fill ~80% of the font size; these sizes match the previous 24/16 pt drawings.
            mode.image
                .font(.system(size: preview ? 15 : 22))
                .frame(width: preview ? 16 : 24, height: preview ? 16 : 24)
        } else {
            Image(systemName: leg.systemImage)
                .font(.system(size: preview ? 14 : (leg.street ? 18 : 24)))
        }
    }
}
