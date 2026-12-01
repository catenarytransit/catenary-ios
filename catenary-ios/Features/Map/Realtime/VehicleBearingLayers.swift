import Foundation
import MapLibre
import MapLibreSwiftDSL
import UIKit

enum VehicleBearingCategory {
    case intercityRail
    case metro
    case tram
    case bus
    case other
}

/// The two bearing sprites and their category-specific zoom curves follow catenary-compose's
/// AddLiveDots.kt and LiveDotStyles.kt. The full 161-point canvas is intentional:
/// its center is the vehicle position, with the north-facing pointer above it.
/// Reference: catenary-compose ff986043c9e7a3df04f12f590975b3dc889d2584.
@MapViewContentBuilder
func vehicleBearingLayers(
    source: ShapeSource,
    category: VehicleBearingCategory,
    pointingIdentifier: String,
    shellIdentifier: String,
    predicate: NSPredicate,
    darkMode: Bool,
    visible: Bool
) -> some StyleLayerCollection {
    let appearance = category.appearance
    let bearingPredicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
        predicate,
        NSPredicate(format: "has_bearing == YES")
    ])

    if let shellImage = UIImage(named: "pointing_shell"),
       let pointingImage = UIImage(named: "pointing50percent") {
        VehicleBearingSymbolLayer(
            base: SymbolStyleLayer(identifier: shellIdentifier, source: source)
                .iconImage(shellImage.withRenderingMode(.alwaysOriginal))
                .iconScale(expression: appearance.scale)
                .iconOffset(expression: appearance.offset)
                .iconRotation(featurePropertyNamed: "bearing")
                .iconAnchor("center")
                .iconAllowsOverlap(true)
                .predicate(bearingPredicate)
                .minimumZoomLevel(appearance.minimumZoom)
                .visible(visible),
            opacity: appearance.shellOpacity
        )

        VehicleBearingSymbolLayer(
            base: SymbolStyleLayer(identifier: pointingIdentifier, source: source)
                .iconImage(pointingImage.withRenderingMode(.alwaysTemplate))
                .iconColor(expression: NSExpression(
                    format: "FUNCTION('#', 'stringByAppendingString:', \(darkMode ? "contrastdarkmodebearing" : "contrastlightmode"))"
                ))
                .iconScale(expression: appearance.scale)
                .iconOffset(expression: appearance.offset)
                .iconRotation(featurePropertyNamed: "bearing")
                .iconAnchor("center")
                .iconAllowsOverlap(true)
                .predicate(bearingPredicate)
                .minimumZoomLevel(appearance.minimumZoom)
                .visible(visible),
            opacity: appearance.filledOpacity
        )
    } else {
        assertionFailure("Missing vehicle bearing images in the asset catalog")
    }
}

private struct VehicleBearingAppearance {
    let minimumZoom: Float
    let scale: NSExpression
    let offset: NSExpression
    let shellOpacity: NSExpression
    let filledOpacity: NSExpression
}

private extension VehicleBearingCategory {
    var appearance: VehicleBearingAppearance {
        switch self {
        case .intercityRail:
            return VehicleBearingAppearance(
                minimumZoom: 5,
                scale: bearingScaleExpression([
                    4: 0.3, 6: 0.4, 8: 0.45, 9: 0.5,
                    11: 0.6, 12: 0.7, 15: 0.8
                ]),
                offset: offsetExpression([9: -6, 10: -5, 12: -4, 13: -3, 15: -2]),
                shellOpacity: zoomExpression([9: 0.3, 11.5: 0.8]),
                filledOpacity: NSExpression(forConstantValue: 0.8)
            )
        case .metro:
            return VehicleBearingAppearance(
                minimumZoom: 8,
                scale: bearingScaleExpression([
                    4: 0.4, 6: 0.5, 8: 0.55, 9: 0.6,
                    11: 0.7, 12: 0.8, 15: 0.9
                ]),
                offset: offsetExpression([9: -5, 10: -5, 12: -5, 13: -5, 15: -5]),
                shellOpacity: zoomExpression([9.8: 0.3, 11: 0.4, 11.5: 0.8]),
                filledOpacity: NSExpression(forConstantValue: 0.6)
            )
        case .tram:
            return VehicleBearingAppearance(
                minimumZoom: 8,
                scale: bearingScaleExpression([
                    4: 0.2, 6: 0.3, 8: 0.4, 9: 0.5,
                    11: 0.6, 12: 0.7, 15: 0.8
                ]),
                offset: offsetExpression([9: -6, 10: -5, 12: -4, 13: -4, 15: -4]),
                shellOpacity: zoomExpression([
                    6: 0.1, 9.8: 0.3, 11: 0.3, 11.5: 0.4, 12: 0.5
                ]),
                filledOpacity: zoomExpression([6: 0.2, 9: 0.4, 11: 0.5, 13: 0.6])
            )
        case .bus:
            return VehicleBearingAppearance(
                minimumZoom: 12,
                scale: bearingScaleExpression([8: 0.3, 9: 0.4, 12: 0.5, 15: 0.6]),
                offset: offsetExpression([9: -4, 10: -5, 12: -5, 13: -5, 15: -5]),
                shellOpacity: zoomExpression([9: 0.05, 10: 0.2, 12: 0.2, 15: 0.5]),
                filledOpacity: NSExpression(forConstantValue: 0.4)
            )
        case .other:
            return VehicleBearingAppearance(
                minimumZoom: 0,
                scale: bearingScaleExpression([
                    4: 0.1, 6: 0.1, 8: 0.15, 9: 0.18,
                    11: 0.2, 12: 0.25, 15: 0.5
                ]),
                offset: offsetExpression([9: -20, 13: -20, 15: -20]),
                shellOpacity: zoomExpression([9: 0.3, 11.5: 0.8]),
                filledOpacity: NSExpression(forConstantValue: 0.6)
            )
        }
    }
}

// The Compose style stops describe the desired visual sizes. The iOS native
// symbol sprite renders larger at the same iconScale; compensate at the
// bearing-only boundary so both the shell and fill stay aligned. Keep the
// category/zoom curves in sync with Compose's LiveDotStyles.kt.
private let iosBearingSpriteScale = 0.5

private func bearingScaleExpression(_ composeStops: [Double: Double]) -> NSExpression {
    zoomExpression(composeStops.mapValues { $0 * iosBearingSpriteScale })
}

private func zoomExpression(_ stops: [Double: Double]) -> NSExpression {
    interpolatingExpression(
        expression: .zoomLevel,
        curveType: .linear,
        parameters: nil,
        stops: NSExpression(forConstantValue: stops)
    )
}

private func offsetExpression(_ stops: [Double: Double]) -> NSExpression {
    // MapLibre's expression-to-JSON conversion (`mgl_jsonExpressionObject`) only knows how to
    // serialize NSArray/NSNumber/etc. stop values, not NSValue(cgVector:) — boxing offsets as
    // NSValue here crashes with "unrecognized selector" once the style is materialized. A bare
    // NSArray isn't enough either: the mbgl expression parser treats any array nested inside an
    // expression as a potential sub-expression unless it's wrapped as ["literal", [...]], which
    // only NSExpression's own conversion emits — so each stop value must itself be an
    // NSExpression wrapping the [x, y] array, not the raw array.
    interpolatingExpression(
        expression: .zoomLevel,
        curveType: .linear,
        parameters: nil,
        stops: NSExpression(forConstantValue: stops.mapValues {
            NSExpression(forConstantValue: [NSNumber(value: 0), NSNumber(value: $0)])
        })
    )
}

/// MapLibreSwiftDSL exposes the other symbol properties but not these three.
/// Delegating materialization keeps its source and image registration intact,
/// and returns the configured native layer through the persistent-layer path.
private struct VehicleBearingSymbolLayer: StyleLayerDefinition {
    var base: SymbolStyleLayer
    let opacity: NSExpression

    var identifier: String { base.identifier }
    var isVisible: Bool {
        get { base.isVisible }
        set { base.isVisible = newValue }
    }
    var minimumZoomLevel: Float? {
        get { base.minimumZoomLevel }
        set { base.minimumZoomLevel = newValue }
    }
    var maximumZoomLevel: Float? {
        get { base.maximumZoomLevel }
        set { base.maximumZoomLevel = newValue }
    }
    var insertionPosition: LayerInsertionPosition {
        get { base.insertionPosition }
        set { base.insertionPosition = newValue }
    }

    func makeStyleLayer(style: MLNStyle) -> StyleLayer {
        MaterializedVehicleBearingLayer(
            base: base.makeStyleLayer(style: style),
            opacity: opacity
        )
    }
}

private struct MaterializedVehicleBearingLayer: StyleLayer {
    var base: StyleLayer
    let opacity: NSExpression

    var identifier: String { base.identifier }
    var isVisible: Bool {
        get { base.isVisible }
        set { base.isVisible = newValue }
    }
    var minimumZoomLevel: Float? {
        get { base.minimumZoomLevel }
        set { base.minimumZoomLevel = newValue }
    }
    var maximumZoomLevel: Float? {
        get { base.maximumZoomLevel }
        set { base.maximumZoomLevel = newValue }
    }
    var insertionPosition: LayerInsertionPosition {
        get { base.insertionPosition }
        set { base.insertionPosition = newValue }
    }

    func makeMLNStyleLayer() -> MLNStyleLayer {
        guard let layer = base.makeMLNStyleLayer() as? MLNSymbolStyleLayer else {
            preconditionFailure("Vehicle bearings require a symbol layer")
        }
        layer.iconOpacity = opacity
        layer.iconRotationAlignment = NSExpression(forConstantValue: "map")
        layer.iconIgnoresPlacement = NSExpression(forConstantValue: true)
        return layer
    }
}
