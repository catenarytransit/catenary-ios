import SwiftUI

/// The whole journey on one line: a coloured segment per leg, a point at the origin, each change and
/// the destination, and a tracker showing the current mode at the rider's position.
///
/// Every leg gets an equal share of the width, so `currentProgress` (0...1) maps onto legs, not time.
/// The bar only moves when the app pushes a new state; it does not tick on its own.
struct SegmentedProgressBar: View {
    let progress: JourneyProgress
    var trackerSize: CGFloat = 24
    var segmentHeight: CGFloat = 6
    var pointSize: CGFloat = 10

    private var segmentCount: Int {
        progress.parts.reduce(0) { count, part in
            if case .segment = part { return count + 1 }
            return count
        }
    }

    var body: some View {
        GeometryReader { geo in
            let spacing: CGFloat = 2
            let pointCount = progress.parts.count - segmentCount
            let gaps = CGFloat(max(progress.parts.count - 1, 0)) * spacing
            let segmentWidth = max(0, (geo.size.width - CGFloat(pointCount) * pointSize - gaps) / CGFloat(max(segmentCount, 1)))
            let position = min(max(progress.currentProgress, 0), 1) * Double(segmentCount)
            let currentSegment = min(Int(position), max(segmentCount - 1, 0))
            let segmentFraction = CGFloat(position - Double(currentSegment))

            ZStack(alignment: .leading) {
                HStack(spacing: spacing) {
                    ForEach(Array(indexedParts.enumerated()), id: \.offset) { _, item in
                        switch item.part {
                        case let .segment(color, _):
                            let tint = Color(hex: color) ?? .accentColor
                            let index = item.segmentIndex
                            Capsule()
                                .fill(Color.secondary.opacity(0.3))
                                .overlay(alignment: .leading) {
                                    Capsule()
                                        .fill(tint)
                                        .frame(width: index < currentSegment ? segmentWidth
                                               : index == currentSegment ? segmentWidth * segmentFraction : 0)
                                }
                                .frame(width: segmentWidth, height: segmentHeight)

                        case let .point(kind):
                            // A point is reached once the rider is on (or past) the segment after it.
                            let reached = progress.currentProgress >= 1
                                || item.segmentIndex < currentSegment
                                || (item.segmentIndex == currentSegment && (segmentFraction > 0 || kind == .origin))
                            Image(systemName: kind == .destination ? "mappin.circle.fill" : "circle.fill")
                                .resizable()
                                .scaledToFit()
                                .frame(width: pointSize, height: pointSize)
                                .foregroundStyle(reached ? Color.primary : Color.secondary.opacity(0.6))
                        }
                    }
                }

                // Tracker centred on the rider's position along the legs.
                let trackerX = xPosition(segment: currentSegment, fraction: segmentFraction,
                                         segmentWidth: segmentWidth, spacing: spacing) - trackerSize / 2
                Circle()
                    .fill(Color.white)
                    .frame(width: trackerSize, height: trackerSize)
                    .overlay(
                        progress.tracker.image
                            .font(.system(size: trackerSize * 0.6))
                            .foregroundStyle(trackerTint)
                    )
                    .offset(x: min(max(trackerX, 0), geo.size.width - trackerSize))
                    .shadow(radius: 2)
            }
            .frame(height: geo.size.height)
        }
        .frame(height: trackerSize)
    }

    private struct IndexedPart {
        let part: JourneyProgress.Part
        /// For a segment, its leg index. For a point, the index of the segment that follows it.
        let segmentIndex: Int
    }

    private var indexedParts: [IndexedPart] {
        var segment = 0
        return progress.parts.map { part in
            defer { if case .segment = part { segment += 1 } }
            return IndexedPart(part: part, segmentIndex: segment)
        }
    }

    /// Distance from the leading edge to `fraction` of the way through segment `segment`.
    private func xPosition(segment: Int, fraction: CGFloat, segmentWidth: CGFloat, spacing: CGFloat) -> CGFloat {
        var x: CGFloat = 0
        var seen = 0
        for part in progress.parts {
            switch part {
            case .point:
                x += pointSize + spacing
            case .segment:
                if seen == segment { return x + segmentWidth * fraction }
                x += segmentWidth + spacing
                seen += 1
            }
        }
        return x
    }

    private var trackerTint: Color {
        for item in indexedParts {
            if case let .segment(color, _) = item.part,
               item.segmentIndex == Int(min(max(progress.currentProgress, 0), 0.999) * Double(segmentCount)) {
                return Color(hex: color) ?? .accentColor
            }
        }
        return .accentColor
    }
}
