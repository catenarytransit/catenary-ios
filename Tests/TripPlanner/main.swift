import Foundation

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    precondition(condition(), message)
}
// Exercise the exact CI injection fixture, including every query field after re-encoding.
let screenshotData = try Data(contentsOf: URL(fileURLWithPath: "Tests/TripPlanner/screenshot-route.json"))
let screenshotEnvelope = try DirectionsRouteEnvelope.decode(screenshotData)
let screenshotRoundTrip = try JSONSerialization.jsonObject(with: JSONEncoder().encode(screenshotEnvelope)) as! NSDictionary
let screenshotOriginal = try JSONSerialization.jsonObject(with: screenshotData) as! NSDictionary
expect(screenshotRoundTrip == screenshotOriginal, "Screenshot injection preserves the complete wire request")
expect(screenshotEnvelope.query.departure_unix_seconds == 1794598300, "Fixed screenshot departure")
var invalidEnvelope = screenshotOriginal as! [String: Any]
invalidEnvelope["type"] = "cancel"
do {
    _ = try DirectionsRouteEnvelope.decode(JSONSerialization.data(withJSONObject: invalidEnvelope))
    fatalError("Non-route screenshot envelope accepted")
} catch DirectionsError.invalidRequest { }
invalidEnvelope["type"] = "route"
invalidEnvelope["requestId"] = "mismatched-id"
do {
    _ = try DirectionsRouteEnvelope.decode(JSONSerialization.data(withJSONObject: invalidEnvelope))
    fatalError("Mismatched screenshot request IDs accepted")
} catch DirectionsError.invalidRequest { }

let origin = DirectionsLocation(name: "Irvine", lat: 33.64, lon: -117.84)
let destination = DirectionsLocation(name: "Los Angeles", lat: 34.05, lon: -118.24)
let date = Date(timeIntervalSince1970: 1794000000)
let departure = try DirectionsRequest(from: origin, to: destination, date: date, arriveBy: false, options: DirectionsOptions())
let departureJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(departure)) as! [String: Any]
expect(departureJSON["departure_unix_seconds"] as? Int64 == 1794000000, "Departure epoch")
expect(departureJSON["arrival_unix_seconds"] == nil, "Arrival field must be omitted")
expect(departureJSON["preTransitModes"] as? [String] == ["WALK"], "Walking access")
expect(abs((departureJSON["pedestrianSpeed"] as! Double) - 1000 / 840) < 0.0001, "Walking pace to metres per second")
expect(departureJSON["detailed_legs"] as? Bool == true, "Detailed legs")
expect(departureJSON["modeAndModeOfOperationFilter"] == nil, "Disabled filters remain unrestricted")
var filtered = DirectionsOptions()
filtered.filterTransportModes = true
filtered.transportModes = [.train, .metro, .coach]
let filteredRequest = try DirectionsRequest(from: origin, to: destination, date: date,
    arriveBy: false, options: filtered)
let filteredJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(filteredRequest)) as! [String: Any]
let includeModes = filteredJSON["modeAndModeOfOperationFilter"] as! [[String: Any]]
expect(includeModes.count == 1, "Inclusive filter is a single entry")
expect(includeModes[0]["exclude"] as? Bool == false, "Filter entry includes selected modes")
expect(includeModes[0]["ptModes"] as? [String] == ["TRAIN", "METRO", "COACH"], "Distinct coach mode retained")
filtered.transportModes = []
let excludedAllRequest = try DirectionsRequest(from: origin, to: destination, date: date,
    arriveBy: false, options: filtered)
let excludedAllJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(excludedAllRequest)) as! [String: Any]
let excludedModes = excludedAllJSON["modeAndModeOfOperationFilter"] as! [[String: Any]]
expect(excludedModes.count == 2, "Zero checked boxes create include then exclude filter")
expect(excludedModes[1]["exclude"] as? Bool == true && excludedModes[1]["ptModes"] as? [String] == ["TRAIN"],
    "Empty mask excludes the sentinel train mode")
let legacyOptions = try JSONDecoder().decode(DirectionsOptions.self,
    from: Data(#"{"cycling":true,"walkingPace":750,"cyclingKmh":20,"accessSeconds":600,"egressSeconds":600,"directSeconds":1800}"#.utf8))
expect(legacyOptions.cycling && !legacyOptions.filterTransportModes,
    "Older saved options default to an unrestricted transport mode mask")
expect(legacyOptions.transportModes == Set(PublicTransportMode.allCases), "Legacy options select all boxes")
var cycling = DirectionsOptions(); cycling.cycling = true; cycling.cyclingKmh = 18
let arrival = try DirectionsRequest(from: origin, to: destination, date: date, arriveBy: true, options: cycling)
let arrivalJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(arrival)) as! [String: Any]
expect(arrivalJSON["departure_unix_seconds"] == nil, "Departure omitted for arrive by")
expect(arrivalJSON["arrival_unix_seconds"] as? Int64 == 1794000000, "Arrival epoch")
expect(arrivalJSON["postTransitModes"] as? [String] == ["BIKE"], "Cycling egress")
expect(arrivalJSON["cyclingSpeed"] as? Double == 5, "km/h to m/s")
do {
    _ = try DirectionsRequest(from: DirectionsLocation(name: "Invalid", lat: .nan, lon: 0), to: destination, date: date, arriveBy: false, options: cycling)
    fatalError("Invalid endpoint accepted")
} catch DirectionsError.invalidRequest { }

let known = decodeDirectionsPolyline("_p~iF~ps|U_ulLnnqC_mqNvxq`@", precision: 5)
expect(known.count == 3 && known[0] == DirectionsCoordinate(lat: 38.5, lon: -120.2), "Standard polyline")
for malformed in ["_", "?", "!!!!!!!!", String(repeating: "~", count: 30)] {
    expect(decodeDirectionsPolyline(malformed).isEmpty, "Malformed geometry: \(malformed)")
}
expect(decodeDirectionsPolyline("??", precision: -1).isEmpty, "Invalid precision")
expect(parseDirectionsCoordinate("34.05, -118.24")?.lon == -118.24, "Signed decimal")
expect(parseDirectionsCoordinate("34.05 N 118.24 W")?.lon == -118.24, "Cardinal decimal")
expect(parseDirectionsCoordinate("34° 3′ 0″ N, 118° 15′ 0″ W")?.lon == -118.25, "DMS")
expect(parseDirectionsCoordinate("91, 0") == nil, "Latitude range")
expect(parseDirectionsCoordinate("-34 N, 118 W") == nil, "Conflicting sign")
expect(parseDirectionsCoordinate("NaN, 0") == nil, "Nonfinite coordinate")

let fixture = #"{"itineraries":[{"startTime":"2026-11-07T10:00:00Z","endTime":"2026-11-07T11:00:00.000Z","legs":[{"mode":"RAIL","routeShortName":"R","unknown":true,"from":{"name":"A","lat":0,"lon":0.25},"to":{"name":"B","lat":0,"lon":0.75},"legGeometry":{"points":"???_c`|@"}}]}],"direct":[{"startTime":"2026-11-07T10:00:00Z","endTime":"2026-11-07T12:00:00Z","legs":[{"mode":"WALK"}]}],"extra":"ignored"}"#
let plan = try JSONDecoder().decode(DirectionsPlan.self, from: Data(fixture.utf8))
expect(plan.journeys.count == 2 && plan.journeys[0].seconds == 3600, "Optional fields, fractional ISO timestamps, backend ranking")
let clipped = directionsCoordinates(plan.journeys[0].legs[0])
expect(clipped.count == 2 && abs(clipped[0].lon - 0.25) < 0.0001 && abs(clipped[1].lon - 0.75) < 0.0001, "Clip within a single shape segment")
var reversed = plan.journeys[0].legs[0]
let oldFrom = reversed.from
reversed.from = reversed.to
reversed.to = oldFrom
let reverseCoordinates = directionsCoordinates(reversed)
expect(reverseCoordinates.first == clipped.last && reverseCoordinates.last == clipped.first, "Reversed shape")
expect(directionsDistance(plan.journeys[0].legs[0])! > 55_000, "Distance uses clipped geometry")
let points = [DirectionsCoordinate(lat: 34, lon: -118), DirectionsCoordinate(lat: 34.1, lon: -118.1)]
expect(decodeDirectionsPolyline(encodeDirectionsPolyline(points)) == points, "Geometry round trip")
let widths = directionsTimelineWidths(plan.journeys[0].legs + plan.journeys[1].legs, width: 160)
expect(widths.count == 2 && widths.allSatisfy { $0 >= 48 } && abs(widths.reduce(0, +) - 160) < 0.001, "Minimum timeline widths and total")
expect(plan.journeys[0].previewTimeGroups.departure.count == 1, "No duplicate boarding time when starting at a stop")
var consecutive = plan.journeys[1]
consecutive.legs = [DirectionsLeg(mode: "WALK", duration: 60), DirectionsLeg(mode: "WALK", duration: 120)]
expect(consecutive.detailLegs.count == 1 && consecutive.detailLegs[0].seconds == 180, "Consecutive walks combined")
print("Trip planner contract, geometry, and presentation fixtures passed")

// Pagination/streaming parity with catenary-compose TripPlannerStreamingTest.kt.
func streamJourney(id: String, hour: Int, mode: String = "BUS") -> DirectionsItinerary {
    DirectionsItinerary(startTime: "2026-11-09T\(hour):00:00Z", endTime: "2026-11-09T\(hour):30:00Z",
        legs: [DirectionsLeg(mode: mode)], id: id)
}

var cyclingPageOptions = DirectionsOptions(); cyclingPageOptions.cycling = true
let pageBase = try DirectionsRequest(from: DirectionsLocation(name: "A", lat: 34.0, lon: -118.0),
    to: DirectionsLocation(name: "B", lat: 35.0, lon: -117.0), date: Date(timeIntervalSince1970: 1793642246),
    arriveBy: true, options: cyclingPageOptions)
let initialQuery = directionsPageQuery(base: pageBase, direction: .before, requestId: "r")
let earlierQuery = directionsPageQuery(base: pageBase, direction: .before, cursor: "opaque-before", requestId: "r")
let laterQuery = directionsPageQuery(base: pageBase, direction: .after, cursor: "opaque-after", requestId: "r")
expect(initialQuery.number_of_results_before == 8 && initialQuery.number_of_results_after == 0, "Initial page uses the full web page size")
expect(earlierQuery.number_of_results_before == 4 && earlierQuery.number_of_results_after == 0, "Earlier follow-up page is smaller")
expect(laterQuery.number_of_results_before == 0 && laterQuery.number_of_results_after == 5, "Later follow-up page is smaller")
expect(laterQuery.page_cursor == "opaque-after", "Cursor carried onto the page query")
expect(initialQuery.pedestrianSpeed == pageBase.pedestrianSpeed && initialQuery.cyclingSpeed == pageBase.cyclingSpeed, "Base query fields preserved")

let earlierPage = DirectionsPlan(itineraries: [streamJourney(id: "earlier", hour: 10)])
let firstPage = DirectionsPlan(itineraries: [streamJourney(id: "initial", hour: 11)], direct: [streamJourney(id: "walk", hour: 10, mode: "WALK")])
let laterPage = DirectionsPlan(itineraries: [streamJourney(id: "later", hour: 12), streamJourney(id: "initial", hour: 11)],
    direct: [streamJourney(id: "walk", hour: 10, mode: "WALK")])
let merged = mergeDirectionsPages([firstPage, laterPage, earlierPage])
expect(merged.map(\.identity) == ["earlier", "walk", "initial", "later"], "Snapshots dedupe and connections stay chronological")

let streamState = DirectionsStreamState(requestId: "request-1")
let finalPage = DirectionsPlan(itineraries: [streamJourney(id: "final", hour: 12)], previousPageCursor: "older", nextPageCursor: "newer")
let partialPage = DirectionsPlan(itineraries: [streamJourney(id: "partial", hour: 11)])
if case .ignored = try streamState.accept(DirectionsStreamMessage(type: "accepted", requestId: "request-1", sequence: nil, response: nil, message: nil)) {} else { fatalError("Unknown frame type must be ignored") }
if case .ignored = try streamState.accept(DirectionsStreamMessage(type: "snapshot", requestId: "other", sequence: 10, response: finalPage, message: nil)) {} else { fatalError("Other request's frame must be ignored") }
guard case .page(let firstAccepted) = try streamState.accept(DirectionsStreamMessage(type: "snapshot", requestId: "request-1", sequence: 2, response: partialPage, message: nil)) else { fatalError("First snapshot must be accepted") }
expect(firstAccepted.itineraries?.first?.id == "partial", "First snapshot's page is returned")
if case .ignored = try streamState.accept(DirectionsStreamMessage(type: "snapshot", requestId: "request-1", sequence: 1, response: finalPage, message: nil)) {} else { fatalError("Stale sequence must be ignored") }
if case .ignored = try streamState.accept(DirectionsStreamMessage(type: "snapshot", requestId: "request-1", sequence: 2, response: finalPage, message: nil)) {} else { fatalError("Non-increasing sequence must be ignored") }
guard case .complete(let completedPage) = try streamState.accept(DirectionsStreamMessage(type: "complete", requestId: "request-1", sequence: nil, response: finalPage, message: nil)) else { fatalError("Complete must terminate the stream") }
expect(completedPage?.itineraries?.first?.id == "final", "Complete always wins over the last snapshot")
do {
    _ = try streamState.accept(DirectionsStreamMessage(type: "error", requestId: "request-1", sequence: nil, response: nil, message: "boom"))
    fatalError("Backend error frame must throw")
} catch DirectionsStreamError.backend(let message) { expect(message == "boom", "Backend error message propagated") }

let wireData = Data(#"""
{"type":"complete","requestId":"r","response":{"itineraries":[
  {"id":"stable","startTime":"2026-11-09T10:00:00Z","endTime":"2026-11-09T10:30:00Z","legs":[]}],
  "previousPageCursor":"before","nextPageCursor":"after","metadata":{}}}
"""#.utf8)
let wireMessage = try JSONDecoder().decode(DirectionsStreamMessage.self, from: wireData)
expect(wireMessage.response?.itineraries?.first?.identity == "stable", "Stable id decoded from camelCase wire fields")
expect(wireMessage.response?.previousPageCursor == "before" && wireMessage.response?.nextPageCursor == "after", "Pagination cursors decoded")

var outOfRangeOptions = DirectionsOptions(); outOfRangeOptions.accessSeconds = 9000; outOfRangeOptions.egressSeconds = 0
let unclamped = try DirectionsRequest(from: origin, to: destination, date: date, arriveBy: false, options: outOfRangeOptions)
expect(unclamped.maxPreTransitTime == 3600 && unclamped.maxPostTransitTime == 1, "Access/egress budgets clamp to Edelweiss's 1...3600 contract")
let unclampedJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(unclamped)) as! [String: Any]
expect(unclampedJSON["timetable_view"] as? Bool == true && unclampedJSON["timeout_seconds"] as? Int == 8, "New Edelweiss contract fields are always sent")

print("Trip planner pagination, streaming, and wire-contract fixtures passed")

// Dense train interchanges keep internal walks compact, while substantial transfers stay visible.
let railLeg = DirectionsLeg(mode: "RAIL", duration: 600, routeType: 2)
let internalWalk = DirectionsLeg(mode: "WALK", duration: 360)
let transferJourney = DirectionsItinerary(startTime: "2099-01-01T10:00:00Z", endTime: "2099-01-01T11:00:00Z",
    legs: [railLeg, internalWalk, railLeg])
expect(transferJourney.previewLegs.count == 2, "Six-minute internal train transfer is hidden")
var longerTransfer = transferJourney
longerTransfer.legs[1].duration = 480
expect(longerTransfer.previewLegs.count == 3, "Eight-minute train transfer stays visible")
let transferWidths = directionsTimelineWidths(longerTransfer.legs, width: 124)
expect(transferWidths == [48, 28, 48], "Walking transfer reserves less width than train badges")
let narrowWidths = directionsTimelineWidths(longerTransfer.legs, width: 62)
expect(narrowWidths == [24, 14, 24], "Narrow timeline scales minimum widths proportionally")
expect(transferJourney.canBeSaved && !firstPage.journeys[0].canBeSaved, "Only future journeys can be newly starred")
do {
    _ = try DirectionsStreamState(requestId: "missing").accept(DirectionsStreamMessage(type: "complete", requestId: "missing", sequence: nil, response: nil, message: nil))
    fatalError("Missing authoritative final response accepted")
} catch let error as URLError { expect(error.code == .cannotParseResponse, "Malformed completion is a transport failure") }
print("Compact transfers, save eligibility, and malformed completion checks passed")
expect(directionsPageAtEdge(direction: nil, firstVisible: 0, lastVisible: 7, count: 8) == nil, "Initial layout never auto-pages")
expect(directionsPageAtEdge(direction: .before, firstVisible: 1, lastVisible: 3, count: 8) == .before, "Scrolling up near the top loads earlier")
expect(directionsPageAtEdge(direction: .after, firstVisible: 4, lastVisible: 6, count: 8) == .after, "Scrolling down near the bottom loads later")
expect(directionsPageAtEdge(direction: .before, firstVisible: 4, lastVisible: 7, count: 8) == nil, "Scrolling up at the bottom never loads later")
expect(directionsPageAtEdge(direction: .after, firstVisible: nil, lastVisible: nil, count: 8) == nil, "Offscreen results never page")
expect(directionsPageAtEdge(direction: .after, firstVisible: 0, lastVisible: 0, count: 0) == nil, "Empty results never page")
print("Scroll direction and pagination edge checks passed")

// Named server zones must win over the device zone and 12-hour clock preferences.
expect(directionsClock("2026-07-01T20:05:00Z", timezone: "America/Los_Angeles") == "13:05", "Summer DST and 24-hour clock")
expect(directionsClock("2026-01-01T20:05:00Z", timezone: "America/Los_Angeles") == "12:05", "Winter timezone offset")
expect(directionsClock("2026-07-01T20:05:00Z", timezone: "Asia/Tokyo") == "05:05", "Arrival across midnight")
expect(directionsClock("bad", timezone: "UTC") == "—", "Invalid timestamp placeholder")
expect(directionsDayHeading("2026-07-01T23:30:00Z", "2026-07-02T00:30:00Z", timezone: "America/Los_Angeles") == nil, "UTC midnight is not local midnight")
expect(directionsDayHeading("2026-07-02T06:30:00Z", "2026-07-02T07:30:00Z", timezone: "America/Los_Angeles") != nil, "Local midnight heading")
let zonedJourney = try JSONDecoder().decode(DirectionsItinerary.self, from: Data("""
{"startTime":"2026-07-01T19:55:00Z","endTime":"2026-07-02T01:15:00Z","legs":[
{"mode":"WALK","startTime":"2026-07-01T19:55:00Z","endTime":"2026-07-01T20:05:00Z"},
{"mode":"RAIL","startTime":"2026-07-01T20:05:00Z","endTime":"2026-07-02T01:05:00Z","from":{"timezone":"America/Los_Angeles"},"to":{"timezone":"America/Denver"},"intermediateStops":[{"timezone":"America/Phoenix"}]},
{"mode":"WALK","startTime":"2026-07-02T01:05:00Z","endTime":"2026-07-02T01:15:00Z"}]}
""".utf8))
expect(zonedJourney.previewTimeGroups.departure.map(\.endpoint) == [true, false], "Overall departure is bold; boarding is secondary")
expect(zonedJourney.previewTimeGroups.arrival.map(\.endpoint) == [false, true], "Alighting is secondary; overall arrival is bold")
expect(zonedJourney.previewTimeGroups.departure.allSatisfy { $0.timezone == "America/Los_Angeles" }, "Departure zone uses boarding stop")
expect(zonedJourney.previewTimeGroups.arrival.allSatisfy { $0.timezone == "America/Denver" }, "Arrival zone uses alighting stop")
expect(zonedJourney.legs[1].intermediateStops?.first?.timezone == "America/Phoenix", "Intermediate stop timezone decoded")

// Trip info uses the service date/start time rather than the boarding date (overnight trips).
let tripInfoFixture = #"{"mode":"BUS","chateau":"test","tripId":"loop","routeId":"1","routeType":3,"tripStartDate":"20261113","tripStartTime":"25:00:00","startTime":"2026-11-14T09:20:00Z","endTime":"2026-11-14T09:30:00Z","from":{"name":"A","stopId":"a"},"to":{"name":"A","stopId":"a"},"fromStopSequence":30,"toStopSequence":50}"#
let tripInfoLeg = try JSONDecoder().decode(DirectionsLeg.self, from: Data(tripInfoFixture.utf8))
let tripSelection = tripInfoLeg.singleTripInfo!
expect(tripSelection.chateauID == "test" && tripSelection.tripID == "loop" && tripSelection.routeID == "1", "Exact trip identifiers")
expect(tripSelection.startDate == "20261113" && tripSelection.startTime == "25:00:00" && tripSelection.routeType == 3, "Overnight trip instance")
let restoredTripLeg = try JSONDecoder().decode(DirectionsLeg.self, from: JSONEncoder().encode(tripInfoLeg))
expect(restoredTripLeg.singleTripInfo == tripSelection, "Saved journeys retain trip info metadata")
let segment = tripSelection.journeySegment!
func tripStop(_ id: String, _ sequence: Int?, _ time: Int64?) throws -> SingleTripStopTime {
    var json: [String: Any] = ["stop_id": id, "longitude": 0, "latitude": 0]
    if let sequence { json["gtfs_stop_sequence"] = sequence }
    if let time { json["scheduled_departure_time_unix_seconds"] = time; json["scheduled_arrival_time_unix_seconds"] = time }
    return try JSONDecoder().decode(SingleTripStopTime.self, from: JSONSerialization.data(withJSONObject: json))
}
let loopStops = try [tripStop("a", 10, segment.from.time - 600), tripStop("b", 20, nil),
    tripStop("a", 30, segment.from.time), tripStop("b", 40, nil), tripStop("a", 50, segment.to.time), tripStop("c", 60, nil)]
let selectedRange = JourneyTripRange(from: 2, to: 4)
expect(JourneyTripRange.resolve(stops: loopStops, segment: segment) == selectedRange, "Sequences distinguish loop stop visits")
let sequenceFreeStops = try loopStops.map { try tripStop($0.stopID, nil, $0.scheduledDepartureTimeUnixSeconds) }
expect(JourneyTripRange.resolve(stops: sequenceFreeStops, segment: segment) == selectedRange, "Scheduled times distinguish repeated visits when sequence is absent")
expect(JourneyTripRange.resolve(stops: loopStops, segment: nil) == nil, "Ordinary trips have no selected segment")
expect(JourneyTripRange.resolve(stops: loopStops, segment: JourneyTripSegment(from: segment.to, to: segment.from)) == nil, "Reversed selections fail safely")
let missingEndpoint = JourneyTripEndpoint(stopID: "missing", sequence: 30, time: segment.from.time)
expect(JourneyTripRange.resolve(stops: loopStops, segment: JourneyTripSegment(from: missingEndpoint, to: segment.to)) == nil, "Missing stops fail safely")
expect(selectedRange.stop(1) == JourneyStopPresentation(active: false, endpoint: false, incomingActive: false, outgoingActive: false), "Earlier stops muted")
expect(selectedRange.stop(2) == JourneyStopPresentation(active: true, endpoint: true, incomingActive: false, outgoingActive: true), "Boarding pearl splits contrast")
expect(selectedRange.stop(3) == JourneyStopPresentation(active: true, endpoint: false, incomingActive: true, outgoingActive: true), "Intermediate stop fully active")
expect(selectedRange.stop(4) == JourneyStopPresentation(active: true, endpoint: true, incomingActive: true, outgoingActive: false), "Alighting pearl splits contrast")
expect(!selectedRange.stop(5).active, "Later stops muted")
for field in ["tripId", "chateau"] {
    var missing = try JSONSerialization.jsonObject(with: Data(tripInfoFixture.utf8)) as! [String: Any]
    missing.removeValue(forKey: field)
    let leg = try JSONDecoder().decode(DirectionsLeg.self, from: JSONSerialization.data(withJSONObject: missing))
    expect(leg.singleTripInfo == nil, "Incomplete trip metadata hides navigation: \(field)")
}
var streetTrip = tripInfoLeg; streetTrip.mode = "WALK"
expect(streetTrip.singleTripInfo == nil, "Street legs do not offer trip info")
var badTimeTrip = tripInfoLeg; badTimeTrip.startTime = "invalid"
expect(badTimeTrip.singleTripInfo != nil && badTimeTrip.singleTripInfo?.journeySegment == nil, "Invalid times disable highlighting, not navigation")
let oldLeg = try JSONDecoder().decode(DirectionsLeg.self, from: Data(#"{"mode":"BUS"}"#.utf8))
expect(oldLeg.singleTripInfo == nil, "Older saved journeys remain readable")
print("Trip info metadata, overnight services, loop matching and segment presentation passed")


// Edelweiss v2 OJP event provenance, on-time delay, changed quay and skipped stops.
let v2Fixture = #"""
{
  "itineraries": [{
    "id": "ojp-rt-example",
    "startTime": "2026-11-19T10:00:00Z",
    "endTime": "2026-11-19T11:03:00Z",
    "legs": [{
      "mode": "RAIL", "tripId": "rt-1", "chateau": "example",
      "startTime": "2026-11-19T10:00:00Z",
      "endTime": "2026-11-19T11:03:00Z",
      "ServiceDeparture": {
        "TimetabledTime": "2026-11-19T10:00:00Z",
        "EstimatedTime": "2026-11-19T10:00:00Z"
      },
      "ServiceArrival": {
        "TimetabledTime": "2026-11-19T11:00:00Z",
        "RecordedAtTime": "2026-11-19T11:03:00Z"
      },
      "from": {"name": "Origin", "timezone": "Europe/Zurich", "PlannedQuay": "3"},
      "to": {"name": "Arrival", "timezone": "Europe/Zurich", "EstimatedQuay": "4"},
      "intermediateStops": [{
        "name": "Skipped", "NotServicedStop": true,
        "ServiceDeparture": {
          "TimetabledTime": "2026-11-19T10:30:00Z",
          "EstimatedTime": "2026-11-19T10:32:00Z"
        }
      }]
    }]
  }]
}
"""#
let v2Plan = try JSONDecoder().decode(DirectionsPlan.self, from: Data(v2Fixture.utf8))
let v2Itinerary = v2Plan.journeys[0]
let v2Leg = v2Itinerary.legs[0]
expect(v2Leg.departureEvent?.delaySeconds == 0, "Explicit realtime on-time must not become nil")
expect(directionsDelayLabel(v2Leg.departureDelaySeconds) == "+0'", "On-time realtime appears as +0'")
expect(v2Leg.arrivalEvent?.delaySeconds == 180, "Recorded arrival is three minutes late")
expect(directionsDelayLabel(v2Leg.arrivalDelaySeconds) == "+3'", "Positive delay is formatted with apostrophe")
expect(directionsDelayLabel(-60) == "-1'", "Negative realtime delays remain visible")
expect(DirectionsEventTime(timetabledTime: "2026-11-19T10:00:00Z").delaySeconds == nil,
    "Timetable alone cannot imply +0' realtime")
expect(v2Itinerary.previewTimeGroups.departure.last?.delaySeconds == 0,
    "Summary delay sits to the right of the left-side boarding time group")
expect(v2Leg.from?.plannedQuay == "3" && v2Leg.to?.estimatedQuay == "4",
    "OJP planned and estimated quays decoded separately")
expect(v2Leg.intermediateStops?.first?.notServicedStop == true,
    "Skipped call preserved")
expect(v2Leg.intermediateStops?.first?.serviceDeparture?.delaySeconds == 120,
    "Intermediate stop delay decoded")
let v2RoundTrip = try JSONDecoder().decode(DirectionsPlan.self, from: JSONEncoder().encode(v2Plan))
expect(v2RoundTrip.journeys[0].legs[0].serviceDeparture?.estimatedTime != nil,
    "Realtime event fields survive saved-journey roundtrip")
print("Edelweiss v2 events, +0' delays, quays and skipped calls passed")

// Visited destinations appear synchronously while the user is typing, ahead of
// asynchronous search results, with case- and diacritic-insensitive matching.
let historyPlace = SearchHistoryItem(
    id: "test|1604-primrose-ios",
    kind: .cypress,
    title: "1604 S Primrose Ave",
    subtitle: "California",
    latitude: 33.0,
    longitude: -117.0
)
SearchHistoryStore.record(historyPlace)
expect(SearchHistoryStore.matchingItems(for: "1604", limit: 10).contains(where: { $0.id == historyPlace.id }),
    "Visited street address is suggested immediately on prefix")
expect(SearchHistoryStore.matchingItems(for: "primrose", limit: 10).contains(where: { $0.id == historyPlace.id }),
    "Middle-word prefix locates a known address")
expect(!SearchHistoryStore.matchingItems(for: "not-the-same-place").contains(where: { $0.id == historyPlace.id }),
    "Unrelated search does not show visited location")
expect(SearchHistoryStore.normalizedSearchText("  CAFÉ   PRIMROSE  ") == "cafe primrose",
    "History normalizes accents and repeated whitespace")
print("Search history instant visited-place prefix matching passed")

// Connection-aware labels, ported from catenary-web #445.
let connectionsFixture = #"""
{
    "connections_per_stop": {
        "platform": {"local":["rail","bus","selected"],"other":["bus"]},
        "station": {"local":["rail","rail","metro","tram","missing"]}
    },
    "connecting_routes": {
        "local": {"rail":{"route_type":2},"bus":{"route_type":3},"selected":{"route_type":2},
                  "metro":{"route_type":1},"tram":{"route_type":0}},
        "other": {"bus":{"route_type":3}}
    }
}
"""#
let tripConnections = try JSONDecoder().decode(SingleTripDataResponse.self, from: Data(connectionsFixture.utf8))
expect(tripConnections.connections.score(stopIDs: ["platform", "station"], chateauID: "local", routeID: "selected") == 12,
       "Connection weights, unique chateau/route IDs, station/platform deduplication and selected-route exclusion")
let restoredConnections = try JSONDecoder().decode(SingleTripDataResponse.self, from: JSONEncoder().encode(tripConnections))
expect(restoredConnections.connections == tripConnections.connections, "Connection metadata survives encoding")
let noConnections = try JSONDecoder().decode(SingleTripDataResponse.self, from: Data("{}".utf8))
expect(noConnections.connections.score(stopIDs: ["platform"], chateauID: "local", routeID: nil) == 0,
       "Missing optional connection metadata remains usable")
let malformedConnections = try JSONDecoder().decode(SingleTripDataResponse.self,
    from: Data(#"{"connections_per_stop":[],"connecting_routes":null}"#.utf8))
expect(malformedConnections.connections.score(stopIDs: ["platform"], chateauID: "local", routeID: nil) == 0,
       "Malformed optional connection metadata remains usable")

func mapLabelStops(_ count: Int, step: Double = 0.025,
                   score: (Int) -> Int = { _ in 0 }) -> [ContextStopLabelCandidate] {
    (0..<count).map { ContextStopLabelCandidate(latitude: 0, longitude: Double($0) * step, connectionScore: score($0)) }
}

for (type, minimum, full) in [(3, 10, 13), (11, 10, 13), (700, 10, 13), (200, 7, 13),
                               (209, 7, 13), (0, 7, 11), (1, 7, 11), (2, 3, 10), (100, 3, 10)] {
    let ranking = ContextStopLabels.rank(mapLabelStops(20), routeType: type)
    expect(ranking.first?.minimumZoom == minimum && ranking.first?.terminalRole == 1,
           "First stop at mode minimum")
    expect(ranking.last?.minimumZoom == minimum && ranking.last?.terminalRole == 2,
           "Last stop at mode minimum")
    expect(ranking.allSatisfy { $0.minimumZoom >= minimum && $0.minimumZoom <= full },
           "All stops eligible by the full-detail zoom")
}
let coachRanking = ContextStopLabels.rank(mapLabelStops(10, step: 0.4) { $0 == 3 ? 4 : 0 }, routeType: 200)
expect(coachRanking[3].minimumZoom == 7 && coachRanking.filter { $0.minimumZoom == 7 }.count < 10,
       "A major coach transfer can appear at z7 without labelling every stop")
let preferredRanking = ContextStopLabels.rank(mapLabelStops(20) { $0 == 6 ? 4 : ($0 == 5 ? 2 : 0) }, routeType: 3)
expect(preferredRanking[6].minimumZoom == 10 && preferredRanking[5].minimumZoom > 10,
       "Rail interchange wins over nearby weaker bus connections")
let mixedRoute = mapLabelStops(40) { $0 < 20 ? 15 : 0 }
let mixedRanking = ContextStopLabels.rank(mixedRoute, routeType: 3)
expect(mixedRanking[20..<39].contains { $0.minimumZoom == 10 }, "Quiet rural portions retain labels")
expect(mixedRanking.filter { $0.minimumZoom <= 10 }.count < mixedRanking.filter { $0.minimumZoom <= 11 }.count,
       "Progressively reveal more stops")
expect(mixedRanking == ContextStopLabels.rank(mixedRoute, routeType: 3), "Deterministic ranking")
expect(ContextStopLabels.rank([], routeType: 3).isEmpty, "Empty route")
expect(ContextStopLabels.rank(mapLabelStops(1), routeType: 3).first?.terminalRole == 1, "Single stop")
let closedLoop = mapLabelStops(20) + mapLabelStops(1)
let loopRanking = ContextStopLabels.rank(closedLoop, routeType: 3)
expect(loopRanking.first?.terminalRole == 1 && loopRanking.last?.terminalRole == 2,
       "Repeated endpoint visits receive distinct terminal roles")
let crossing = [179.99, 180, -179.99].map {
    ContextStopLabelCandidate(latitude: 0, longitude: $0, connectionScore: 0)
}
expect(ContextStopLabels.rank(crossing, routeType: 3)[1].minimumZoom > 10, "Short antimeridian crossing")

let timedStop = try JSONDecoder().decode(SingleTripStopTime.self, from: Data(
    #"{"stop_id":"hub","name":"Hub","longitude":0,"latitude":0,"timezone":"UTC","scheduled_departure_time_unix_seconds":3600,"schedule_relationship":1}"#.utf8
))
var timedState = SingleTripStopState(raw: timedStop, realtimeArrivalTime: 7200, realtimeDepartureTime: 7500,
                                   realtimeArrivalDifference: nil, realtimeDepartureDifference: nil)
let mapFormatter = DateFormatter()
mapFormatter.calendar = Calendar(identifier: .gregorian)
mapFormatter.locale = Locale(identifier: "en_GB_POSIX")
mapFormatter.dateFormat = "HH:mm"
expect(timedState.contextMapLabel(tripTimezone: nil, formatter: mapFormatter) == "(X) 02:05 Hub", "Realtime departure and cancellation")
timedState.realtimeDepartureTime = nil
expect(timedState.contextMapLabel(tripTimezone: nil, formatter: mapFormatter) == "(X) 02:00 Hub", "Realtime arrival fallback")
timedState.realtimeArrivalTime = nil
expect(timedState.contextMapLabel(tripTimezone: nil, formatter: mapFormatter) == "(X) 01:00 Hub", "Scheduled departure fallback")
print("Context stop connection decoding, ranking, termini, zoom thresholds and arrival labels passed")

var dateFreeTrip = tripInfoLeg
dateFreeTrip.tripStartDate = nil
expect(dateFreeTrip.singleTripInfo != nil && dateFreeTrip.singleTripInfo?.startDate == nil, "Optional service date cannot gate trip info")
let noCoordinates = try JSONDecoder().decode(SingleTripStopTime.self, from: Data(#"{"stop_id":"x","longitude":null}"#.utf8))
expect(noCoordinates.latitude == nil && noCoordinates.longitude == nil, "Missing coordinates retain stop calls")
var rail = tripInfoLeg
rail.chateau = "nationalrailuk"
rail.agencyId = "uk:gn"
rail.tripShortName = "1A23"
expect(rail.railOperatorName == "Great Northern" && rail.railLogo?.lastPathComponent == "GN-logo.svg", "Namespaced GN branding")
expect(rail.displayTrainNumber == "1A23" && !rail.railShowsRouteName, "National Rail headcode plus operator")
rail.agencyId = "EL"
expect(rail.displayTrainNumber == nil && rail.railShowsRouteName && rail.railLogo?.lastPathComponent == "Elizabeth_line_roundel.png", "Elizabeth line suppresses headcodes and preserves name")
expect(NationalRailUtils.agencyIconURL(agencyID: nil, agencyName: "First Greater Western", dark: true)?.lastPathComponent == "GreaterWesternRailwayBrighter.svg", "GWR dark logo and alias")
var first = tripInfoLeg
first.startTime = "2026-12-28T10:00:00Z"
first.endTime = "2026-12-28T10:30:00Z"
first.serviceDeparture = nil
first.serviceArrival = nil
first.from?.serviceDeparture = nil
first.to?.serviceArrival = nil
let midpoint = directionsDate("2026-12-28T10:15:00Z")!
expect(first.transitProgress(at: midpoint) == 0.5, "Midpoint marker")
expect(first.transitProgress(at: directionsDate(first.endTime)!) == nil, "Alighting removes marker")
first.cancelled = true
expect(first.transitProgress(at: midpoint) == nil, "Cancelled trip has no marker")
first.cancelled = false
var delayed = first
delayed.serviceArrival = DirectionsEventTime(timetabledTime: first.endTime, estimatedTime: "2026-12-28T10:40:00Z")
var egress = first
egress.mode = "WALK"
egress.startTime = first.endTime
egress.endTime = "2026-12-28T10:35:00Z"
let delayedJourney = DirectionsItinerary(startTime: first.startTime!, endTime: egress.endTime!, duration: nil, transfers: nil, legs: [delayed, egress], id: nil)
expect(delayedJourney.estimatedJourneyEnd == directionsDate("2026-12-28T10:45:00Z"), "Delay propagates through egress")
expect(!delayedJourney.journeyEnded(at: directionsDate("2026-12-28T10:42:00Z")!), "Delayed walk does not mark journey ended")
var layer = LayerCategorySettings()
expect(layer.effectiveRoutesMinZoom("bus") == 11 && layer.effectiveBusLabelsMinZoom == 13, "Bus defaults")
layer.routesMinZoom = 6
expect(layer.effectiveRoutesMinZoom("bus") == 8, "Backend bus tile floor")
layer.routesMinZoom = 14.2
expect(layer.effectiveBusLabelsMinZoom == 14, "Labels respect shape threshold")
layer.shapes = false
expect(!layer.routeLabelsVisible && layer.labelshapes, "Parent route toggle preserves preference")
layer.stops = false
expect(!layer.stopLabelsVisible && layer.labelstops, "Parent stop toggle preserves preference")
let legacyLayerData = try JSONEncoder().encode(LayerCategorySettings())
let legacyLayer = try JSONDecoder().decode(LayerCategorySettings.self, from: legacyLayerData)
expect(legacyLayer.routesMinZoom == nil && legacyLayer.effectiveRoutesMinZoom("localrail") == 5, "Old settings preserve default")
print("Compose parity contracts passed")

let arrivalGuard = Date(timeIntervalSince1970: 100_000)
expect(!journeyHasArrived(expectedArrival: arrivalGuard, now: arrivalGuard.addingTimeInterval(-181), distanceMeters: 0, hasPosition: true), "Early proximity cannot end a journey")
expect(journeyHasArrived(expectedArrival: arrivalGuard, now: arrivalGuard.addingTimeInterval(-180), distanceMeters: 75, hasPosition: true), "Arrival proximity window")
expect(!journeyHasArrived(expectedArrival: arrivalGuard, now: arrivalGuard.addingTimeInterval(3600), distanceMeters: 500, hasPosition: true), "Position away from destination prevents auto-end")
expect(!journeyHasArrived(expectedArrival: arrivalGuard, now: arrivalGuard.addingTimeInterval(899), distanceMeters: nil, hasPosition: false), "Offline completion waits 15 minutes")
expect(journeyHasArrived(expectedArrival: arrivalGuard, now: arrivalGuard.addingTimeInterval(900), distanceMeters: nil, hasPosition: false), "Offline completion fallback")
expect(journeyShouldShow(start: arrivalGuard, now: arrivalGuard.addingTimeInterval(-10800), distanceMeters: 5000), "Three-hour five-kilometre guidance window")
expect(!journeyShouldShow(start: arrivalGuard, now: arrivalGuard.addingTimeInterval(-10801), distanceMeters: 0), "Too early for guidance")
expect(journeyShouldShow(start: arrivalGuard, now: arrivalGuard, distanceMeters: nil), "Guide after departure even offline")
let transferFixture = try JSONDecoder().decode(DirectionsItinerary.self, from: Data(#"{"startTime":"2026-12-28T10:00:00Z","endTime":"2026-12-28T11:00:00Z","legs":[{"mode":"RAIL","chateau":"a","to":{"name":"Station","stopId":"a","lat":1,"lon":1,"platform":"4"}},{"mode":"WALK","from":{"lat":1,"lon":1},"to":{"lat":1,"lon":1}},{"mode":"RAIL","chateau":"a","from":{"name":"Station","stopId":"a","lat":1,"lon":1,"platform":"4"}}]}"#.utf8))
let tf = transferFixture.transferFocus(at: 1)
expect(tf?.samePlatform == true && tf?.distanceMeters == nil, "Same platform transfer")
expect(tf?.points.isEmpty == false, "Same platform still has location")
expect(transferFixture.transferFocus(at: 0) == nil, "Transit segment is not a transfer")
var differentPlatform = transferFixture
differentPlatform.legs[2].from?.platform = "5"
expect(differentPlatform.transferFocus(at: 1)?.samePlatform == false, "Different quay wins over shared station")
print("Journey tracking and transfer contracts passed")
