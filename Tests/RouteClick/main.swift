import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

precondition(RouteClickAPI.routeIDs(#"{"a,b","NULL",NULL,IC}"#) == ["a,b", "NULL", "IC"])
precondition(RouteClickAPI.routeIDs(#"{"broken}"#).isEmpty)
precondition(RouteClickAPI.routeIDs(#"["B1",null,"B2"]"#) == ["B1", "B2"])
precondition(RouteClickAPI.routeIDs(["Ferry"]) == ["Ferry"])
precondition(RouteClickAPI.routeIDs(nil).isEmpty)

let id = "FR:Line::85c9b33c-99d6-4eb1-9be9-9ace0179c60d:"
let row = try JSONDecoder().decode(RailSegmentRoute.self, from: Data(
    """
    {"chateau":"fr","route_id":"\(id)","name":"P33 · \(id)","color":null}
    """.utf8))
precondition(row.displayName == "P33" && row.route_id == id)
precondition(RailSegmentRoute(chateau: "fr", route_id: id, name: id, color: nil).displayName == "Rail")

let key = RailSegmentKey(onestop_feed_id: "f-sncb", chateau: "sncb",
                         group_id: "SNCB", segment_id: String(repeating: "a", count: 64))
let request = try RouteClickAPI.request(for: [key][...])
precondition(request.httpMethod == "POST" && request.url?.path == "/rail_segment_routes")
let keys = try JSONDecoder().decode([RailSegmentKey].self, from: request.httpBody!)
precondition(keys == [key])

let slim: [String: Any] = [
    "chateau": "sncb", "route_type": 2.0, "geometry_type": "segment",
    "scope": "operator_map", "onestop_feed_id": key.onestop_feed_id,
    "group_id": key.group_id, "segment_id": key.segment_id
]
let inline: [String: Any] = [
    "chateau": "fr", "route_type": 2, "geometry_type": "segment",
    "scope": "colour_map", "routes": #"["IC","P33"]"#,
    "route_label": "Regional", "color": "#abcdef"
]
let ferry: [String: Any] = [
    "chateau": "ferry", "route_type": 4, "routes": "{F1}",
    "route_label": "Ferry"
]
let malformed = slim.merging(["segment_id": "bad"]) { _, new in new }
let localRail = slim.merging(["route_type": 1]) { _, new in new }
let explicit = inline.merging(["route_id": "explicit"]) { _, new in new }
let otherGroup = slim.merging(["group_id": "Other"]) { _, new in new }
let hits = RouteClickAPI.renderedRoutes([slim, slim, inline, inline, ferry, malformed, localRail, explicit])
precondition(hits.lookup?.segments == [key])
precondition(hits.routes.map(\.routeID) == ["IC", "P33", "F1", "explicit"])
precondition(hits.routes[0].color == "abcdef")
precondition(hits.routes[2].color == "515152" && hits.routes[2].routeType == 4)
precondition(RouteClickAPI.renderedRoutes([inline, ferry]).lookup == nil)
precondition(RouteClickAPI.renderedRoutes([malformed, localRail]).lookup == nil)
precondition(RouteClickAPI.renderedRoutes([]).routes.isEmpty)
precondition(RouteClickAPI.renderedRoutes([]).lookup == nil)
let grouped = RouteClickAPI.renderedRoutes([slim, otherGroup]).lookup!
precondition(grouped.segments.count == 2 && grouped.identity != RouteClickLookup(segments: [key]).identity)
precondition(grouped == RouteClickAPI.renderedRoutes([otherGroup, slim, otherGroup]).lookup!)
let emptyGroup = slim.merging(["group_id": ""]) { _, new in new }
precondition(RouteClickAPI.renderedRoutes([emptyGroup]).lookup?.segments.first?.group_id == "")
let many = RouteClickLookup(segments: (0..<129).map {
    RailSegmentKey(onestop_feed_id: key.onestop_feed_id, chateau: key.chateau,
                   group_id: String($0), segment_id: key.segment_id)
})
precondition(many.batches.map(\.count) == [64, 64, 1])
for batch in many.batches {
    let batchRequest = try RouteClickAPI.request(for: batch)
    let decoded = try JSONDecoder().decode([RailSegmentKey].self, from: batchRequest.httpBody!)
    precondition(decoded == Array(batch))
}
print("Route tile parsing, membership batching and identities passed")
