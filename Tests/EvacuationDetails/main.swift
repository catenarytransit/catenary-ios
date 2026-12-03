import Foundation

func expect(_ value: @autoclosure () -> Bool, _ message: String) {
    precondition(value(), message)
}

let statewide = EvacuationDetails.from(source: .statewide, properties: [
    "STATUS": "Evacuation Order", "ZONE_ID": "US-CA-XTU-PVL-E036", "COUNTY": "TULARE",
    "NOTES": "Flooding", "EDIT_DATE": 1695249188000 as Int64, "PUBLIC_INFO": NSNull(),
    "SHAPE__Area": 123
])
expect(statewide.status == "Evacuation Order" && statewide.tone == .order, "Order preserved")
expect(statewide.fields.contains(.init(label: "Notes", value: "Flooding")), "Original notes")
expect(statewide.fields.contains(.init(label: "Zone last edited", value: "2023-09-20 23:53:08 UTC")), "ArcGIS epoch milliseconds")
expect(!statewide.fields.contains { $0.label == "Public information" || $0.label == "SHAPE__Area" }, "No null or geometry metadata")
let combined = EvacuationDetails.from(source: .combined, properties: [
    "zone_status": "Advisory", "zone_id": "KRN-722-B", "zone_status_reason": "Soil instability",
    "north_of": "Cane Peak Court", "last_updated": "2026-12-01T08:00:00-08:00",
    "data_source_name": "Genasys Protect",
    "original_source_url": "https://protect.genasys.com/zones/US-CA-XKE-KRN-722-B"
])
expect(combined.status == "Advisory" && combined.tone == .advisory, "Advisory is not an order")
expect(combined.fields.contains(.init(label: "Reason", value: "Soil instability")), "Source reason")
expect(combined.fields.contains(.init(label: "North of", value: "Cane Peak Court")), "Boundary")
expect(combined.fields.contains(.init(label: "Last updated", value: "2026-12-01 16:00:00 UTC")), "ISO offset time")
expect(combined.officialURL?.host == "protect.genasys.com", "Official zone link")
expect(EvacuationDetails.from(source: .losAngeles, properties: ["Label": "Mandatory"]).tone == .order, "LA order")
expect(EvacuationDetails.from(source: .losAngeles, properties: ["Label": "Warning"]).status == "Evacuation Warning", "LA warning")
expect(EvacuationDetails.from(source: .manual, properties: ["status": "set"]).tone == .warning, "Manual warning")
expect(EvacuationDetails.from(source: .manual, properties: ["status": "go"]).tone == .order, "Manual order")
expect(EvacuationDetails.from(source: .manual, properties: [:]).status == "Evacuation status unavailable", "Missing status")
expect(EvacuationDetails.from(source: .statewide, properties: ["STATUS": "Evacuation/Advisory Lifted"]).tone == .lifted, "Lifted is not an order")
let fallback = EvacuationDetails.from(source: .combined, properties: [
    "original_source_url": "http://example.com", "url": "https://example.com/zone",
    "last_updated": "invalid", "zone_id": true
])
expect(fallback.officialURL?.absoluteString == "https://example.com/zone", "Safe provider fallback")
expect(fallback.fields.isEmpty, "Malformed timestamp and boolean are ignored")
for link in ["javascript:alert(1)", "https://user:secret@example.com/", "https:///zone", "http://example.com"] {
    expect(EvacuationDetails.from(source: .combined, properties: ["url": link]).officialURL == nil, "Unsafe URL rejected")
}
expect(Set(EvacuationSource.hitTestOrder) == Set(EvacuationSource.allCases), "All four sources selectable")
expect(EvacuationSource.allCases.allSatisfy { $0.labelLayerID.hasSuffix("_txt") && $0.labelLayerID != $0.boundsLayerID }, "Text-only hit testing")
expect(EvacuationSource.statewide.feedURL.lastPathComponent == "evac_california.json", "Original source schema URL")
expect(EvacuationSource.combined.feedURL.lastPathComponent == "ca_evacuations.json", "Combined source schema URL")
print("Evacuation details regression tests passed")
