import Foundation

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
