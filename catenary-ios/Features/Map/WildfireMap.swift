//
//  WildfireMap.swift
//  catenary-ios
//
//  Swift/MapLibre port of catenary-compose's WildfireMap.kt.
//

import Combine
import CoreLocation
import Foundation
import MapLibre
import MapLibreSwiftDSL
import UIKit

enum WildfireMapIdentifiers {
    static let evacuationCASource = "wildfire-evacuation-ca"
    static let originalEvacuationCASource = "wildfire-evacuation-ca-original"
    static let manualEvacuationSource = "wildfire-evacuation-manual"
    static let losAngelesEvacuationSource = "wildfire-los-angeles-evacuation"
    static let fireNamesSource = "firenames"
    static let modisSource = "wildfire-modis"
    static let viirsSource = "wildfire-viirs-nw"
}

private enum WildfireMapURLs {
    static let watchDutyEvents = URL(
        string: "https://fireboundscache.catenarymaps.org/data/watchduty_events.json"
    )!
    static let modis = URL(
        string: "https://raw.githubusercontent.com/catenarytransit/fire-bounds-cache/refs/heads/main/data/modis.json"
    )!
    static let viirs = URL(
        string: "https://fireboundscache.catenarymaps.org/data/viirs_nw.json"
    )!
}

private struct WatchDutyFireData: Decodable {
    let name: String?
    let lat: Double?
    let lng: Double?
    let isActive: Bool?
    let data: WatchDutyFireDetails?
}

private struct WatchDutyFireDetails: Decodable {
    let acreage: Double?
    let containment: Int?
    let manualDeactivationStarted: Bool?
}

@MainActor
final class WildfireMapData: ObservableObject {
    private(set) var fireFeatures: [MLNPointFeature] = []

    var onFeaturesChanged: (([MLNPointFeature]) -> Void)? {
        didSet {
            onFeaturesChanged?(fireFeatures)
        }
    }

    func run() async {
        defer { stop() }

        while !Task.isCancelled {
            do {
                let (data, response) = try await URLSession.shared.data(
                    from: WildfireMapURLs.watchDutyEvents
                )
                guard let httpResponse = response as? HTTPURLResponse,
                      (200..<300).contains(httpResponse.statusCode) else {
                    throw URLError(.badServerResponse)
                }

                let fires = try await Task.detached(priority: .utility) {
                    let decoder = JSONDecoder()
                    decoder.keyDecodingStrategy = .convertFromSnakeCase
                    return try decoder.decode([WatchDutyFireData].self, from: data)
                }.value
                try Task.checkCancellation()
                publish(makeFireFeatures(from: fires))
            } catch is CancellationError {
                break
            } catch {
                print("WildfireMap: failed to fetch Watch Duty events: \(error)")
            }

            do {
                try await Task.sleep(for: .seconds(30))
            } catch {
                break
            }
        }
    }

    func stop() {
        publish([])
    }

    private func publish(_ features: [MLNPointFeature]) {
        fireFeatures = features
        onFeaturesChanged?(features)
    }

    private func makeFireFeatures(from fires: [WatchDutyFireData]) -> [MLNPointFeature] {
        fires.compactMap { fire in
            guard fire.isActive == true,
                  fire.data?.manualDeactivationStarted != true,
                  let latitude = fire.lat,
                  let longitude = fire.lng else {
                return nil
            }

            let acreage = fire.data?.acreage ?? 0
            let hectares = acreage * 0.4046
            let hectaresRounded = String(format: "%.1f", hectares)
            let name = fire.name ?? L10n.string("Unknown Fire")

            let feature = MLNPointFeature()
            feature.coordinate = CLLocationCoordinate2D(
                latitude: latitude,
                longitude: longitude
            )
            feature.attributes = [
                "name": name,
                "acreage": String(acreage),
                "ha": hectares,
                "ha_rounded": hectaresRounded,
                "containment": String(fire.data?.containment ?? 0),
                "display_name": "\(name) \(hectaresRounded)ha",
                "icon_size": iconSizeCategory(forHectares: hectares)
            ]
            return feature
        }
    }

    private func iconSizeCategory(forHectares hectares: Double) -> String {
        switch hectares {
        case ..<100:
            "small"
        case ..<1_000:
            "medium"
        case ..<5_000:
            "large"
        default:
            "very-large"
        }
    }
}

@MapViewContentBuilder
func wildfireMapLayers(
    fireFeatures: [MLNPointFeature],
    darkMode: Bool
) -> some StyleLayerCollection {
    let modisSource = MLNShapeSource(
        identifier: WildfireMapIdentifiers.modisSource,
        url: WildfireMapURLs.modis,
        options: nil
    )
    let viirsSource = MLNShapeSource(
        identifier: WildfireMapIdentifiers.viirsSource,
        url: WildfireMapURLs.viirs,
        options: nil
    )
    let fireNamesSource = ShapeSource(identifier: WildfireMapIdentifiers.fireNamesSource) {
        for feature in fireFeatures {
            feature
        }
    }

    let fireTextColor = darkMode
        ? UIColor(red: 1, green: 0xAA / 255, blue: 0xAA / 255, alpha: 1)
        : UIColor(red: 0xAA / 255, green: 0, blue: 0, alpha: 1)
    let labelHaloColor = darkMode
        ? UIColor(red: 15 / 255, green: 23 / 255, blue: 42 / 255, alpha: 0.85)
        : UIColor(white: 1, alpha: 0.85)
    let orangeFire = UIColor(red: 1, green: 0x75 / 255, blue: 0x1F / 255, alpha: 1)
    let redFire = UIColor(red: 1, green: 0x1A / 255, blue: 0x1A / 255, alpha: 1)

    // The existing combined feed keeps its persistent native source ID.
    // Add the original statewide and manual feeds to match web parity.
    evacuationLayers(source: .statewide, identifier: WildfireMapIdentifiers.originalEvacuationCASource, darkMode: darkMode)
    evacuationLayers(source: .combined, identifier: WildfireMapIdentifiers.evacuationCASource, darkMode: darkMode)
    evacuationLayers(source: .losAngeles, identifier: WildfireMapIdentifiers.losAngelesEvacuationSource, darkMode: darkMode)
    evacuationLayers(source: .manual, identifier: WildfireMapIdentifiers.manualEvacuationSource, darkMode: darkMode)

    SymbolStyleLayer(identifier: "firenameslabelwd", source: fireNamesSource)
//        .iconImage(
//            featurePropertyNamed: "icon_size",
//            mappings: [
//                "small": wildfireFlameImage(pointSize: 12),
//                "medium": wildfireFlameImage(pointSize: 16),
//                "large": wildfireFlameImage(pointSize: 20),
//                "very-large": wildfireFlameImage(pointSize: 24)
//            ],
//            default: wildfireFlameImage(pointSize: 12)
//        )
        .iconAllowsOverlap(true)
        .text(expression: NSExpression(format: "display_name"))
        .textOffset(CGVector(dx: 0, dy: 1.5))
        .textAnchor("top")
        .textFontNames(["Arimo-Medium"])
        .textFontSize(
            interpolatedBy: .zoomLevel,
            curveType: .linear,
            parameters: nil,
            stops: NSExpression(forConstantValue: [6: 6, 12: 14])
        )
        .textAllowsOverlap(true)
        .textColor(fireTextColor)
        .textHaloColor(labelHaloColor)
        .textHaloWidth(1)
        .minimumZoomLevel(5.5)

    CircleStyleLayer(identifier: "modis", source: modisSource)
        .color(expression: NSExpression(
            forMLNInterpolating: NSExpression(forKeyPath: "BRIGHTNESS"),
            curveType: MLNExpressionInterpolationMode.linear,
            parameters: nil,
            stops: NSExpression(forConstantValue: [
                310.64: orangeFire,
                508.63: redFire
            ])
        ))
        .circleOpacity(expression: NSExpression(
            forMLNInterpolating: NSExpression(forKeyPath: "BRIGHTNESS"),
            curveType: MLNExpressionInterpolationMode.linear,
            parameters: nil,
            stops: NSExpression(forConstantValue: [
                310.64: 0.3,
                508.63: 0.5
            ])
        ))
        .radius(
            interpolatedBy: .zoomLevel,
            curveType: .linear,
            parameters: nil,
            stops: NSExpression(forConstantValue: [
                5: 1,
                9: 5,
                12: 15,
                15: 22,
                22: 50
            ])
        )
        .minimumZoomLevel(5)

    CircleStyleLayer(identifier: "viirs_nw", source: viirsSource)
        .color(expression: NSExpression(
            forMLNInterpolating: NSExpression(forKeyPath: "frp"),
            curveType: MLNExpressionInterpolationMode.linear,
            parameters: nil,
            stops: NSExpression(forConstantValue: [
                3: orangeFire,
                100: redFire
            ])
        ))
        .circleOpacity(expression: NSExpression(
            forMLNInterpolating: NSExpression(forKeyPath: "frp"),
            curveType: MLNExpressionInterpolationMode.linear,
            parameters: nil,
            stops: NSExpression(forConstantValue: [
                3: 0.1,
                10: 0.3,
                100: 0.4
            ])
        ))
        .radius(
            interpolatedBy: .zoomLevel,
            curveType: .linear,
            parameters: nil,
            stops: NSExpression(forConstantValue: [
                5: 0.3,
                9: 1.6,
                12: 5,
                15: 13,
                22: 16
            ])
        )
        .minimumZoomLevel(5)
}

private func wildfireFlameImage(pointSize: CGFloat) -> UIImage {
    let configuration = UIImage.SymbolConfiguration(pointSize: pointSize, weight: .bold)
    let image = UIImage(systemName: "flame.fill", withConfiguration: configuration) ?? UIImage()
    return image.withTintColor(
        UIColor(red: 1, green: 0x33 / 255, blue: 0, alpha: 1),
        renderingMode: .alwaysOriginal
    )
}

// Status-specific colors and smaller low-zoom text follow Compose. Preserve
// lifted/advisory semantics from web, and never color an unknown status as an order.
private func evacuationColor(_ source: EvacuationSource, order: UIColor, warning: UIColor,
                             lifted: UIColor, neutral: UIColor) -> NSExpression {
    func matching(_ values: [String], color: UIColor, otherwise: NSExpression) -> NSExpression {
        NSExpression(forConditional: NSPredicate(format: "%K IN %@", source.statusKey, values),
                     trueExpression: NSExpression(forConstantValue: color), falseExpression: otherwise)
    }
    return matching(source.orderValues, color: order,
        otherwise: matching(source.warningValues, color: warning,
            otherwise: matching(source.liftedValues, color: lifted,
                otherwise: NSExpression(forConstantValue: neutral))))
}

@MapViewContentBuilder
private func evacuationLayers(source: EvacuationSource, identifier: String, darkMode: Bool) -> some StyleLayerCollection {
    let nativeSource = MLNShapeSource(identifier: identifier, url: source.feedURL, options: nil)
    let statusExpression = NSExpression(forKeyPath: source.statusKey)
    let orderColor = UIColor(red: 0xDD / 255, green: 0x33 / 255, blue: 0, alpha: 1)
    let warningColor = UIColor(red: 1, green: 0xC1 / 255, blue: 0x07 / 255, alpha: 1)
    let greenColor = UIColor(red: 0x10 / 255, green: 0xB0 / 255, blue: 0, alpha: 1)
    let textOrder = darkMode ? UIColor(red: 1, green: 0.66, blue: 0.66, alpha: 1)
        : UIColor(red: 0.8, green: 0, blue: 0, alpha: 1)
    let textWarning = darkMode ? UIColor(red: 1, green: 0.84, blue: 0.31, alpha: 1)
        : UIColor(red: 0.56, green: 0.39, blue: 0, alpha: 1)
    let textLifted = darkMode ? UIColor(red: 0.6, green: 1, blue: 0.6, alpha: 1)
        : UIColor(red: 0.13, green: 0.45, blue: 0.17, alpha: 1)
    let halo = darkMode ? UIColor(red: 15 / 255, green: 23 / 255, blue: 42 / 255, alpha: 0.85)
        : UIColor(white: 1, alpha: 0.85)
    let label: NSExpression = {
        if source == .losAngeles || source == .manual {
            return NSExpression(forConditional: NSPredicate(format: "%K IN %@", source.statusKey, source.orderValues),
                trueExpression: NSExpression(forConstantValue: "Evacuation Order"),
                falseExpression: NSExpression(forConditional: NSPredicate(format: "%K == %@", source.statusKey, source == .manual ? "set" : "Warning"),
                    trueExpression: NSExpression(forConstantValue: "Evacuation Warning"),
                    falseExpression: statusExpression))
        }
        return statusExpression
    }()

    FillStyleLayer(identifier: source.boundsLayerID, source: nativeSource)
        .fillColor(expression: evacuationColor(source, order: orderColor, warning: warningColor,
                                             lifted: greenColor, neutral: .gray))
        .fillOpacity(interpolatedBy: .zoomLevel, curveType: .linear, parameters: nil,
                     stops: NSExpression(forConstantValue: source == .losAngeles
                        ? [9: 0.2, 12: 0.1, 15: 0.1]
                        : [9: 0.3, 12: 0.2, 15: 0.2, 16: 0.15]))
        .minimumZoomLevel(5)

    SymbolStyleLayer(identifier: source.labelLayerID, source: nativeSource)
        .text(expression: label)
        .textFontNames(["Arimo-Bold"])
        .textFontSize(interpolatedBy: .zoomLevel, curveType: .linear, parameters: nil,
                      stops: NSExpression(forConstantValue: [6: 4, 7: 5.5, 8: 8.5, 9: 13]))
        .textColor(expression: evacuationColor(source, order: textOrder, warning: textWarning,
                                               lifted: textLifted, neutral: darkMode ? .lightGray : .darkGray))
        .textHaloColor(halo)
        .textHaloWidth(0.8)
        .predicate(NSPredicate(format: "%K != nil AND %K != ''", source.statusKey, source.statusKey))
        .minimumZoomLevel(6)
}
