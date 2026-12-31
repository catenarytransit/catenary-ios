import CoreLocation
import SwiftUI

private struct SearchDebounceKey: Equatable {
    let origin: DirectionsLocation?
    let destination: DirectionsLocation?
    let time: Date
    let now: Bool
    let arriveBy: Bool
    let options: DirectionsOptions
}

/// The drawer only hosts map interactions; the complete planning flow owns an opaque screen.
struct TripPlannerPresentation: View {
    @ObservedObject var model: TripPlannerModel
    @ObservedObject var locationManager: LocationManager
    @EnvironmentObject private var navigator: viewObject

    private var fullscreen: Bool { model.mapPicking == nil && !model.usingMap }
    var body: some View {
        Group {
            if fullscreen {
                Color(uiColor: .systemGroupedBackground)
            } else {
                TripPlannerScreen(model: model, locationManager: locationManager)
                    .background(Color(uiColor: .systemGroupedBackground))
            }
        }
        .onAppear {
            if !model.mapState.visible { model.open(currentLocation: locationManager.lastKnownLocation) }
        }
        .onDisappear {
            if !navigator.catenaryStack.contains(model.navigationDestination) { model.leave() }
        }
        .fullScreenCover(isPresented: Binding(
            get: { fullscreen && navigator.currentStackItem == model.navigationDestination },
            set: { _ in } // Presentation is controlled by navigation and the map/list action.
        )) {
            TripPlannerScreen(model: model, locationManager: locationManager, fullscreen: true)
                .interactiveDismissDisabled()
        }
    }
}

struct TripPlannerScreen: View {
    @ObservedObject var model: TripPlannerModel
    @ObservedObject var locationManager: LocationManager
    var fullscreen = false
    @EnvironmentObject private var navigator: viewObject
    @StateObject private var search = SearchViewModel()
    @StateObject private var liveJourney = JourneyLivePresentation()
    @FocusState private var focused: Bool?
    @State private var showsOptions = false
    @ObservedObject private var tracking = ActiveJourneyStore.shared
    @State private var showsTimeSheet = false
    @State private var recent: [DirectionsLocation] = []
    @State private var skeletonPulse = false
    @State private var pagingDirection: ConnectionDirection?
    @State private var visibleJourneys: [String: CGRect] = [:]
    @State private var resultsHeight: CGFloat = 0
    @State private var pagingAnchor: String?

    @AppStorage("usUnits") private var usUnits = false
    private let recentKey = "tripPlanner.recent.v1"

    private var debounceKey: SearchDebounceKey {
        SearchDebounceKey(origin: model.origin, destination: model.destination, time: model.time,
            now: model.now, arriveBy: model.arriveBy, options: model.options)
    }

    var body: some View {
        VStack(spacing: 8) {
            if !model.details {
                if fullscreen { plannerNavigation }
                inputCard
            }
            if let picking = model.mapPicking {
                Label("Move the map to choose a location", systemImage: "mappin")
                    .font(.subheadline)
                HStack {
                    Button("Cancel") { model.mapPicking = nil; model.editing = picking; navigator.presDetent = .height(350) }
                    Spacer()
                    Button("Use this location") {
                        let center = navigator.visibleCoordinateBounds.catenarySearchCenter
                        model.choose(picking, location: DirectionsLocation(name: String(format: "%.6f, %.6f", center.latitude, center.longitude), coordinate: center, mapPicked: true))
                        navigator.presDetent = .height(350)
                    }.buttonStyle(.plain).padding(10)
                        .foregroundStyle(.white)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 10))
                }
            } else if let editing = model.editing {
                endpointSearch(editing)
            } else if model.details, let itinerary = model.chosen {
                if let transfer = model.transferFocus {
                    HStack {
                        Text(transfer.distanceMeters.map { JourneyL10n.format("directions_transfer_walk_distance", "Walk: %@", directionsFormattedDistance($0)) } ?? JourneyL10n.string("directions_change", "Change"))
                            .font(.headline)
                        Spacer()
                        Button { model.closeTransfer() } label: {
                            Image(systemName: "xmark").frame(width: 44, height: 44)
                        }.accessibilityLabel(JourneyL10n.string("directions_close_transfer_map", "Close transfer map"))
                    }.padding(12)
                    Spacer()
                } else if model.usingMap { mapModeHeader(visibleJourney(itinerary)) } else { details(visibleJourney(itinerary)) }
            } else {
                results
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(Color.primary)
        .buttonStyle(.plain)
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .accessibilityIdentifier(fullscreen ? "planner.fullscreen" : "planner.map-controls")
        .onAppear {
            loadRecent()
            markScreenshotReady()
        }
        .catenaryOnChange(of: model.loading) { _, loading in
            if loading { pagingAnchor = nil; pagingDirection = nil }
            markScreenshotReady()
        }
        .onDisappear {
            if !navigator.catenaryStack.contains(model.navigationDestination) { model.leave() }
            search.reset()
        }
        .catenaryOnChange(of: focused) { _, endpoint in
            if let endpoint { model.beginEditing(endpoint); navigator.presDetent = .large; performSearch(endpoint) }
        }
        .catenaryOnChange(of: model.editing) { _, endpoint in
            if endpoint == nil { focused = nil; search.reset() }
        }
        .catenaryOnChange(of: locationManager.lastKnownLocation?.latitude) { _, _ in
            model.resolveCurrentOrigin(locationManager.lastKnownLocation)
        }
        .catenaryOnChange(of: model.usingMap) { _, usingMap in
            navigator.presDetent = .height(350)
        }
        .task(id: model.details && model.chosen?.identity != tracking.active?.snapshot.itinerary.identity ? model.chosen?.identity : nil) {
            if !model.screenshotAutomation { await liveJourney.observe(model.details && model.chosen?.identity != tracking.active?.snapshot.itinerary.identity ? model.chosen : nil) }
        }
        .task(id: debounceKey) {
            guard model.canSearch, !model.searched else { return }
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, model.canSearch, !model.searched else { return }
            model.search()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if fullscreen, let active = tracking.active, tracking.guidanceVisible, focused == nil, model.editing == nil, !model.isActiveJourney {
                ActiveJourneyBar(active: active, itinerary: tracking.visible(active.snapshot.itinerary), location: locationManager.lastKnownLocation) {
                    navigator.openActiveJourney()
                }
            }
        }
        .sheet(isPresented: $showsOptions) {
            optionsSheet.presentationBackground(Color(uiColor: .systemGroupedBackground))
        }
        .alert(JourneyL10n.string("journey_tracking_switch_title", "Start this trip?"), isPresented: Binding(
            get: { tracking.switchCandidate != nil },
            set: { if !$0 { tracking.switchCandidate = nil } }
        )) {
            Button(JourneyL10n.string("journey_tracking_switch_dismiss", "Dismiss"), role: .cancel) { tracking.switchCandidate = nil }
            Button(JourneyL10n.string("journey_tracking_switch_confirm", "Start trip")) {
                tracking.confirmSwitch()
            }
        } message: {
            Text(JourneyL10n.format("journey_tracking_switch_message", "You are on an active trip to %@. Do you want to switch to this trip? You can save this trip to receive notifications later.", tracking.active?.snapshot.destination?.name ?? ""))
        }
        .sheet(isPresented: $showsTimeSheet) {
            TripPlannerTimeSheet(time: model.time, isNow: model.now, arriveBy: model.arriveBy) { time, isNow, arriveBy in
                model.arriveBy = arriveBy; model.now = isNow; model.time = time
            }
            .presentationDetents([.height(480)])
            .presentationBackground(Color(uiColor: .systemGroupedBackground))
        }
    }
    private var plannerNavigation: some View {
        HStack(spacing: 12) {
            Button { focused = nil; navigator.pop() } label: {
                Image(systemName: "arrow.backward").frame(width: 44, height: 44)
            }.accessibilityLabel("Back").accessibilityIdentifier("planner.back")
            Text("Directions").font(.headline)
            Spacer()
            Button { focused = nil; navigator.home() } label: {
                Image(systemName: "house").frame(width: 44, height: 44)
            }.accessibilityLabel("Home")
        }
    }
    private func markScreenshotReady() {
#if DEBUG || SCREENSHOT_AUTOMATION
        guard let screen = ScreenshotLaunchConfiguration.current.plannerScreen else { return }
        ScreenshotReadiness.shared.setPlannerStatus("screen=\(screen) fullscreen=\(fullscreen) loading=\(model.loading) journeys=\(model.itineraries.count) details=\(model.details) selected=\(model.selected) error=\(model.error ?? "none")")
        guard !model.loading else { return }
        if let error = model.error {
            ScreenshotReadiness.shared.failPlanner("Routing failed: \(error)")
            return
        }
        guard model.itineraries.count >= 3 else {
            ScreenshotReadiness.shared.failPlanner("Routing returned \(model.itineraries.count) journeys; need at least three")
            return
        }
        guard screen == "results" ? !model.details : model.details && model.selected == (Int(screen) ?? 0) - 1 else { return }
        // Route layers and the camera fit are installed on the next SwiftUI update.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            ScreenshotReadiness.shared.markPlannerReady(requiresMap: !fullscreen)
        }
#endif
    }

    private var inputCard: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                DirectionsEndpointRail(originIsCurrent: model.origin?.isCurrentLocation == true,
                    destinationIsCurrent: model.destination?.isCurrentLocation == true)
                    .frame(width: 24)
                    .foregroundStyle(.secondary)
                VStack(spacing: 4) {
                    endpointField(true)
                    Divider()
                    endpointField(false)
                }
                Button { focused = nil; search.reset(); model.swap() } label: {
                    Image(systemName: "arrow.up.arrow.down").frame(width: 44, height: 44)
                }.accessibilityLabel("Swap origin and destination")
            }
            Divider()
            HStack(spacing: 12) {
                timeButton
                Divider().frame(height: 24)
                Button { focused = nil; showsOptions = true } label: {
                    Image(systemName: model.options.cycling ? "bicycle" : "figure.walk")
                        .font(.body)
                        .frame(width: 24, height: 24)
                        .overlay(alignment: .topTrailing) {
                            if model.options != DirectionsOptions() {
                                Circle().fill(Color.accentColor).frame(width: 8, height: 8).offset(x: 3, y: -3)
                            }
                        }
                }
                .accessibilityLabel(model.options.cycling ? "Cycling options" : "Walking options")
            }
        }
        .padding(10)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.primary.opacity(0.16), lineWidth: 1))
        .shadow(color: .black.opacity(0.12), radius: 5, y: 2)
    }
    private var timeButton: some View {
        Button { focused = nil; showsTimeSheet = true } label: {
            HStack(spacing: 6) {
                Image(systemName: model.now ? "clock.badge.checkmark" : "calendar.badge.clock")
                Text(timeLabel).font(.subheadline.weight(.semibold)).monospacedDigit().lineLimit(1)
                if model.now {
                    Text("Now").font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor)
                }
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private var timeLabel: String {
        let prefix = L10n.string(model.arriveBy ? "Arrival" : "Departure")
        let reference = model.now ? Date() : model.time
        return "\(prefix) \(tripPlannerDayLabel(reference)) \(tripPlannerClockLabel(reference))"
    }
    private func endpointField(_ origin: Bool) -> some View {
        TextField(origin ? "Origin" : "Destination", text: Binding(
            get: { origin ? model.originText : model.destinationText },
            set: { newValue in
                // A programmatic text update (e.g. choosing a result while the field is still
                // focused) can echo back through this setter with the unchanged value. Treating
                // that echo as a fresh edit would wipe out the just-chosen location and reopen
                // the picker, so only genuine edits (a different string) should reach model.edit.
                let current = origin ? model.originText : model.destinationText
                guard newValue != current else { return }
                model.edit(origin, text: newValue); performSearch(origin)
            }
        ))
        .focused($focused, equals: origin)
        .textFieldStyle(.plain)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .submitLabel(.search)
        .onSubmit {
            if model.canSearch {
                focused = nil; model.search(); navigator.presDetent = .height(350)
            }
        }
        .frame(minHeight: 40)
    }
    private func performSearch(_ origin: Bool) {
        let query = origin ? model.originText : model.destinationText
        search.query = query
        search.search(query: query, userLocation: locationManager.lastKnownLocation,
            mapCenter: navigator.visibleCoordinateBounds.catenarySearchCenter)
    }
    private func choose(_ origin: Bool, _ location: DirectionsLocation) {
        focused = nil; search.reset(); model.choose(origin, location: location)
        remember(location)
        navigator.presDetent = .height(350)
    }
    private func loadRecent() {
        guard let data = UserDefaults.standard.data(forKey: recentKey),
              let decoded = try? JSONDecoder().decode([DirectionsLocation].self, from: data) else { return }
        recent = decoded.filter(\.isValid)
    }
    /// Only free-form chosen places are worth remembering; pins and current-location are already one tap away.
    private func remember(_ location: DirectionsLocation) {
        guard !location.isCurrentLocation, !location.isMapLocation else { return }
        let updated = Array((([location] + recent.filter {
            $0.name != location.name || abs($0.lat - location.lat) > 0.00001 || abs($0.lon - location.lon) > 0.00001
        })).prefix(20))
        recent = updated
        if let data = try? JSONEncoder().encode(updated) { UserDefaults.standard.set(data, forKey: recentKey) }
    }
    /// Blend planner-local and app-wide visited places so prior addresses
    /// appear before the debounced search responds (e.g. "1604").
    private func matchingVisitedPlaces(_ query: String) -> [DirectionsLocation] {
        let needle = SearchHistoryStore.normalizedSearchText(query)
        guard !needle.isEmpty else { return [] }
        let local = recent.filter { location in
            let title = SearchHistoryStore.normalizedSearchText(location.name)
            return title.hasPrefix(needle) || title.contains(" " + needle)
        }
        let global = SearchHistoryStore.matchingItems(for: query, limit: 12).compactMap { item -> DirectionsLocation? in
            guard let lat = item.latitude, let lon = item.longitude else { return nil }
            let location = DirectionsLocation(name: item.title, lat: lat, lon: lon)
            return location.isValid ? location : nil
        }
        var found: [DirectionsLocation] = []
        for item in local + global {
            guard !found.contains(where: { sameVisitedLocation(item, $0) }) else { continue }
            found.append(item)
            if found.count == 6 { break }
        }
        return found
    }

    private func sameVisitedLocation(_ a: DirectionsLocation, _ b: DirectionsLocation) -> Bool {
        let titleA = SearchHistoryStore.normalizedSearchText(a.name)
        let titleB = SearchHistoryStore.normalizedSearchText(b.name)
        guard titleA == titleB else { return false }
        let latDistance = (a.lat - b.lat) * 111_195
        let lonDistance = (a.lon - b.lon) * 111_195 * cos((a.lat + b.lat) * .pi / 360)
        return hypot(latDistance, lonDistance) < 25
    }

    private func endpointSearch(_ origin: Bool) -> some View {
        let query = origin ? model.originText : model.destinationText
        let matches = matchingVisitedPlaces(query)
        let newResults = search.rows.filter { row in
            guard let candidate = row.directionsLocation else { return true }
            return !matches.contains(where: { sameVisitedLocation($0, candidate) })
        }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(matches.enumerated()), id: \.offset) { _, location in
                    Button { choose(origin, location) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "clock")
                                .frame(width: 24)
                                .foregroundStyle(.secondary)
                            Text(location.name).foregroundStyle(.primary)
                            Spacer(minLength: 4)
                        }
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
                Button {
                    if let coordinate = locationManager.lastKnownLocation {
                        choose(origin, DirectionsLocation(name: "Current location", coordinate: coordinate, current: true))
                    } else { locationManager.checkLocationAuthorization() }
                } label: { Label("Current location", systemImage: "location.fill").padding() }
                Button {
                    focused = nil; search.reset(); model.editing = nil; model.mapPicking = origin
                    navigator.presDetent = .height(350)
                } label: { Label("Choose on map", systemImage: "mappin.and.ellipse").padding() }
                if let coordinate = parseDirectionsCoordinate(query) {
                    Button { choose(origin, coordinate) } label: { Label(coordinate.name, systemImage: "number").padding() }
                }
                if search.isLoading { ProgressView().frame(maxWidth: .infinity).padding() }
                if query.isEmpty {
                    ForEach(Array(recent.prefix(12).enumerated()), id: \.offset) { _, location in
                        Button { choose(origin, location) } label: {
                            HStack {
                                Image(systemName: "clock.arrow.circlepath").frame(width: 24).foregroundStyle(.secondary)
                                Text(location.name)
                                Spacer(minLength: 4)
                            }.padding(.vertical, 8)
                        }.buttonStyle(.plain)
                        Divider()
                    }
                }
                ForEach(newResults) { row in
                    if let location = row.directionsLocation {
                        Button { choose(origin, location) } label: {
                            HStack {
                                Image(systemName: row.directionsSystemImage)
                                    .frame(width: 24).foregroundStyle(.secondary)
                                    .padding()
                                plannerSearchRow(row)
                                Spacer(minLength: 4)
                                if let current = locationManager.lastKnownLocation {
                                    Text(directionsFormattedDistance(CLLocation(latitude: location.lat, longitude: location.lon).distance(from: CLLocation(latitude: current.latitude, longitude: current.longitude))))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }.padding(.vertical, 8)
                        }.buttonStyle(.plain)
                        Divider()
                    }
                }
            }
        }
    }
    @ViewBuilder private func plannerSearchRow(_ row: SearchRow) -> some View {
        switch row {
        case let .cypress(feature, _): CypressSearchResultRow(feature: feature)
        case let .osmStation(station, _): OsmStationSearchResultRow(station: station)
        case let .stop(_, stop, routes, agencies, _, _):
            StopSearchResultRow(stop: stop, routes: routes, agencyNames: agencies, distanceMetres: nil)
        case .route: EmptyView()
        }
    }
    private func dateHeading(for index: Int) -> String? {
        guard index > 0, model.itineraries.indices.contains(index) else { return nil }
        let itinerary = model.itineraries[index]
        return directionsDayHeading(model.itineraries[index - 1].startTime,
            itinerary.startTime, timezone: itinerary.departureTimezone)
    }
    private var results: some View {
        ScrollViewReader { proxy in
        ScrollView {
            LazyVStack(spacing: 8) {
                if let error = model.error {
                    Text(error).foregroundStyle(.secondary).padding()
                    if model.itineraries.isEmpty { Button("Try again") { model.search() } }
                } else if model.searched, !model.loading, model.itineraries.isEmpty {
                    Label("No journeys found. Try another time or increase the access limits.", systemImage: "tram")
                        .padding()
                }
                connectionEdge(earlier: true)
                if model.loading, model.itineraries.isEmpty {
                    ForEach(0..<3, id: \.self) { _ in connectionSkeleton }
                }
                ForEach(Array(model.itineraries.enumerated()), id: \.element.identity) { index, itinerary in
                    VStack(alignment: .leading, spacing: 4) {
                        if let heading = dateHeading(for: index) {
                            Text(heading).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                                .padding(.horizontal, 4)
                        }
                        Button {
                            model.selectJourney(itinerary)
                            navigator.presDetent = .height(350)
                        } label: { JourneyPreview(itinerary: itinerary, dimDepartedText: true) }
                        .buttonStyle(.plain)
                    }
                    .background(GeometryReader { geometry in
                        Color.clear.preference(key: JourneyBoundsKey.self,
                            value: [itinerary.identity: geometry.frame(in: .named("connections"))])
                    })
                }
                connectionEdge(earlier: false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .scrollBounceBehavior(.always)
        .accessibilityIdentifier("planner.results")
        .coordinateSpace(name: "connections")
        .catenaryOnGeometryChange(for: CGFloat.self) { $0.size.height } action: { _, height in resultsHeight = height }
        .onPreferenceChange(JourneyBoundsKey.self) { bounds in
            visibleJourneys = bounds
            requestVisiblePage()
        }
        .modifier(DirectionsResultsScrollObserver { delta in
            pagingDirection = delta > 0 ? .after : .before
            requestVisiblePage()
        })
        .catenaryOnChange(of: model.earlierLoading) { _, busy in
            if !busy, let pagingAnchor, !model.earlierError {
                self.pagingAnchor = nil
                pagingDirection = nil
                Task { @MainActor in
                    await Task.yield()
                    proxy.scrollTo(pagingAnchor, anchor: .top)
                }
            }
        }
        }
    }
    private func requestVisiblePage() {
        guard !model.screenshotAutomation, model.error == nil, !model.loading else { return }
        let visible = model.itineraries.indices.filter {
            guard let frame = visibleJourneys[model.itineraries[$0].identity] else { return false }
            return frame.maxY > 0 && frame.minY < resultsHeight
        }
        let edge = directionsPageAtEdge(direction: pagingDirection, firstVisible: visible.first,
            lastVisible: visible.last, count: model.itineraries.count)
        if edge == .before, model.canLoadEarlier, !model.earlierError {
            pagingAnchor = visible.first.map { model.itineraries[$0].identity }
            pagingDirection = nil
            model.loadConnections(earlier: true)
        } else if edge == .after, model.canLoadLater, !model.laterError {
            pagingDirection = nil
            model.loadConnections(earlier: false)
        }
    }
    /// Retrying a failed page keeps the current results and cursor intact.
    private func connectionEdge(earlier: Bool) -> some View {
        let busy = earlier ? model.earlierLoading : model.laterLoading
        let canRetry = earlier ? model.earlierError && model.canLoadEarlier : model.laterError && model.canLoadLater
        return Group {
            if busy {
                ProgressView().frame(maxWidth: .infinity).padding(8)
            } else if canRetry {
                Button { model.loadConnections(earlier: earlier) } label: { Image(systemName: "arrow.clockwise") }
                    .frame(maxWidth: .infinity).padding(8)
            }
        }
    }
    private var connectionSkeleton: some View {
        VStack(alignment: .leading, spacing: 12) {
            RoundedRectangle(cornerRadius: 6).frame(width: 140, height: 18)
            RoundedRectangle(cornerRadius: 6).frame(height: 28)
        }
        .foregroundStyle(Color.secondary.opacity(skeletonPulse ? 0.65 : 0.25))
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
        .onAppear {
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { skeletonPulse = true }
        }
    }
    /// The same summary and controls remain available above the map and in fullscreen details.
    private func mapModeHeader(_ itinerary: DirectionsItinerary) -> some View {
        VStack {
            journeySummary(itinerary)
            Spacer(minLength: 0)
        }
    }
    private func summaryAction(_ label: String, icon: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 20))
                .frame(width: 44, height: 44)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: Circle())
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.15)))
                .shadow(color: .black.opacity(0.12), radius: 2, y: 2)
        }
        .buttonStyle(.plain).foregroundStyle(Color.primary)
        .accessibilityLabel(label).disabled(!enabled)
    }
    private func journeySummary(_ itinerary: DirectionsItinerary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            summaryAction("Journeys", icon: "arrow.backward") {
                if model.isSavedJourney { navigator.pop() } else { model.details = false }
            }
            VStack(alignment: .leading, spacing: 0) {
                Text("\(model.originText) → \(model.destinationText)")
                    .font(model.isSavedJourney ? .body : .headline).lineLimit(2).padding(.horizontal, 12).padding(.top, 12)
                JourneyPreview(itinerary: itinerary, embedded: true, showEnded: true)
                Color.clear.frame(height: 24)
            }
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 12) {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        let saved = model.savedJourneys[model.chosen?.identity ?? itinerary.identity] != nil
                        summaryAction(saved ? "Unsave journey" : "Save journey", icon: saved ? "star.fill" : "star",
                            enabled: !model.savingJourney && (saved || itinerary.canBeSaved)) { model.toggleSavedJourney() }
                    }
                    if !model.streetOnly || model.isSavedJourney {
                        summaryAction(model.usingMap ? "List" : "Map", icon: model.usingMap ? "list.bullet" : "map") {
                            model.mapMode.toggle()
                        }
                    }
                    Spacer(minLength: 2)
                    let isCurrent = tracking.active?.snapshot.itinerary.identity == itinerary.identity
                    Button {
                        if isCurrent {
                            tracking.end(expectedIdentity: itinerary.identity)
                        } else {
                            tracking.start(TripPlannerModel.SavedDirectionsJourney(
                                itinerary: model.chosen ?? itinerary,
                                origin: model.origin,
                                destination: model.destination
                            ))
                        }
                    } label: {
                        Text(isCurrent ? JourneyL10n.string("journey_tracking_end", "End") : JourneyL10n.string("journey_tracking_start", "Start"))
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 18)
                            .frame(height: 38)
                            .foregroundStyle(isCurrent ? Color(red: 0.35, green: 0.05, blue: 0.07) : .white)
                            .background(isCurrent ? Color(red: 1, green: 0.67, blue: 0.7) : Color(red: 0.08, green: 0.24, blue: 0.62),
                                        in: Capsule())
                    }
                    .accessibilityIdentifier("journey.tracking.start-end")
                }.padding(.leading, 12).offset(y: 22)
            }
            .padding(.bottom, 22)
            if let error = model.saveError { Text(error).font(.caption).foregroundStyle(.red) }
        }
    }
    private func details(_ itinerary: DirectionsItinerary) -> some View {
        VStack(spacing: 4) {
            journeySummary(itinerary).padding(.horizontal, 20).padding(.top, 4)
            ScrollView {
                let legs = itinerary.detailLegs
                TimelineView(.periodic(from: .now, by: 1)) { tick in
                let ended = itinerary.journeyEnded(at: tick.date)
                LazyVStack(alignment: .leading, spacing: 12) {
                    DirectionsJourneyEndpoint(name: model.originText, first: true, ended: ended)
                    ForEach(legs.indices, id: \.self) { index in
                        DirectionsLegView(leg: legs[index], ended: ended, transfer: itinerary.transferFocus(at: index), onOpenTransfer: { model.openTransfer($0); navigator.presDetent = .height(350) })
                    }
                    DirectionsJourneyEndpoint(name: model.destinationText, first: false, ended: ended)
                }.padding(12)
                }
            }.id(model.chosen?.identity)
        }
    }
    private func visibleJourney(_ itinerary: DirectionsItinerary) -> DirectionsItinerary {
        if tracking.active?.snapshot.itinerary.identity == itinerary.identity { return tracking.visible(itinerary) }
        return liveJourney.visible(itinerary)
    }

    private func travelMode(cycling: Bool) -> some View {
        let selected = model.options.cycling == cycling
        return Button {
            var next = model.options
            next.cycling = cycling
            next.accessSeconds = cycling ? 1800 : 900
            next.egressSeconds = cycling ? 1800 : 900
            model.options = next
        } label: {
            Label(cycling ? JourneyL10n.string("directions_cycle", "Cycle") : JourneyL10n.string("directions_walk", "Walk / Run"), systemImage: cycling ? "bicycle" : "figure.walk")
                .font(.subheadline.weight(.medium))
                .padding(10)
                .background(selected ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.12), in: Capsule())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var optionsSheet: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(JourneyL10n.string("directions_advanced_search", "Advanced search"))
                    .font(.headline)
                Spacer()
                Button {
                    showsOptions = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(JourneyL10n.string("directions_done", "Done"))
                .accessibilityIdentifier("planner.advanced.close")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 6)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        travelMode(cycling: false)
                        travelMode(cycling: true)
                        Spacer()
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Speed").font(.headline)
                        Text(JourneyL10n.format("directions_walk_pace", "Walking pace: %lld:%02lld min/km (%.1f km/h)", Int64(model.options.walkingPace / 60), Int64(model.options.walkingPace.truncatingRemainder(dividingBy: 60)), 3600 / model.options.walkingPace))
                        Slider(value: Binding(get: { 1440 - min(1200, max(240, model.options.walkingPace)) }, set: { model.options.walkingPace = 1440 - $0 }), in: 240...1200, step: 30)
                        Text(JourneyL10n.format("directions_cycle_speed", "Cycling speed: %.1f km/h", model.options.cyclingKmh))
                        Slider(value: $model.options.cyclingKmh, in: 5...40, step: 1)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        limit("directions_access_limit", fallback: "Maximum time to transit: %@", value: $model.options.accessSeconds)
                        limit("directions_egress_limit", fallback: "Maximum time from transit: %@", value: $model.options.egressSeconds)
                        limit("directions_direct_limit", fallback: "Direct walk/cycle limit: %@", value: $model.options.directSeconds)
                    }

                    Divider()

                    Toggle(JourneyL10n.string("directions_filter_transport", "Filter means of transport"), isOn: $model.options.filterTransportModes)
                        .tint(.accentColor)
                        .font(.headline)
                        .accessibilityIdentifier("planner.advanced.filter")

                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(PublicTransportMode.allCases, id: \.self) { mode in
                            let selected = model.options.transportModes.contains(mode)
                            Button {
                                if selected {
                                    model.options.transportModes.remove(mode)
                                } else {
                                    model.options.transportModes.insert(mode)
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: selected ? "checkmark.square.fill" : "square")
                                        .font(.title3)
                                        .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                                        .frame(width: 26)
                                    Text(JourneyL10n.string("directions_mode_" + mode.rawValue.lowercased(), mode.title))
                                        .foregroundStyle(Color.primary)
                                    Spacer()
                                }
                                .frame(minHeight: 38)
                                .contentShape(Rectangle())
                            }
                            .accessibilityLabel(Text(JourneyL10n.string("directions_mode_" + mode.rawValue.lowercased(), mode.title)))
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .accessibilityIdentifier("planner.mode.\(mode.rawValue)")
                            .disabled(!model.options.filterTransportModes)
                        }
                    }
                    .opacity(model.options.filterTransportModes ? 1 : 0.35)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.visible)
            Divider()
            Button {
                model.options = DirectionsOptions()
            } label: {
                Text(JourneyL10n.string("directions_reset", "Reset options"))
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 48)
            }
            .buttonStyle(.borderedProminent)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .accessibilityIdentifier("planner.advanced.reset")
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
    private func limit(_ key: String, fallback: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading) {
            Text(JourneyL10n.format(key, fallback, directionsDurationLabel(value.wrappedValue)))
            // Match Edelweiss's 1...3600-second budget contract.
            Slider(value: value, in: 60...3600, step: 60)
        }
    }
}

extension SearchRow {
    var directionsSystemImage: String {
        switch self {
        case .cypress: return "mappin.and.ellipse"
        case .stop: return "tram.fill"
        case .osmStation: return "building.2.fill"
        case .route: return "point.topleft.down.to.point.bottomright.curvepath"
        }
    }
    var directionsLocation: DirectionsLocation? {
        let result: DirectionsLocation?
        switch self {
        case let .cypress(feature, _):
            result = feature.coordinate.map { DirectionsLocation(name: feature.properties?.name ?? "Location", coordinate: $0) }
        case let .stop(_, stop, _, _, _, _):
            result = stop.point.map { DirectionsLocation(name: stop.name ?? "Stop", lat: $0.y, lon: $0.x) }
        case let .osmStation(station, _):
            result = station.point.map { DirectionsLocation(name: station.name ?? "Station", lat: $0.y, lon: $0.x) }
        case .route: result = nil
        }
        return result?.isValid == true ? result : nil
    }
}

func directionsFormattedDistance(_ meters: Double) -> String {
    TransitFormatting.distance(meters, useImperial: UserDefaults.standard.bool(forKey: "usUnits"))
}

struct JourneyPreview: View {
    let itinerary: DirectionsItinerary
    var compact = false
    var embedded = false
    var dimDepartedText = false
    var showEnded = false
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { tick in
        let times = itinerary.previewTimeGroups
        let ended = itinerary.journeyEnded(at: tick.date)
        let legs = itinerary.previewLegs
        let active = legs.firstIndex { $0.transitProgress(at: tick.date) != nil }
        VStack(spacing: compact ? 0 : 8) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                timeGroup(times.departure)
                Spacer(minLength: 2)
                Text(directionsDurationLabel(itinerary.seconds)).font(.subheadline.weight(.medium))
                    .lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 2)
                timeGroup(times.arrival)
            }.monospacedDigit().opacity(ended || (dimDepartedText && itinerary.firstTransitDeparted(at: tick.date)) ? 0.7 : 1)
            if !compact {
                GeometryReader { proxy in
                    let width = max(proxy.size.width, CGFloat(directionsTimelineMinimums(legs).reduce(0, +)))
                    let widths = directionsTimelineWidths(legs, width: Double(width))
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 0) {
                            ForEach(legs.indices, id: \.self) { index in
                                DirectionsTimelineSegment(leg: legs[index], trailing: index == legs.count - 1 && index > 0, progress: index == active ? legs[index].transitProgress(at: tick.date) : nil)
                                    .frame(width: CGFloat(widths[index]))
                            }
                        }
                    }
                }.frame(height: 50).transition(.opacity).opacity(ended ? 0.7 : 1)
            }
            if showEnded && ended {
                Text("Journey ended").font(.subheadline).fontWeight(.regular)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(10)
        .background(embedded ? Color.clear : Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .animation(.easeInOut(duration: 0.22), value: compact)
        }
    }
    private func timeGroup(_ markers: [DirectionsTimeMarker]) -> some View {
        HStack(spacing: 4) {
            ForEach(markers.indices, id: \.self) { index in
                Text(directionsClock(markers[index].time, timezone: markers[index].timezone))
                    .font(.system(size: markers[index].endpoint ? 16 : 14, weight: markers[index].endpoint ? .bold : .regular))
                    .foregroundStyle(markers[index].endpoint ? Color.primary : Color.secondary)
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
            if let delay = markers.last?.delaySeconds, let label = directionsDelayLabel(delay) {
                Text(label)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(delay > 0 ? Color.orange : Color.secondary)
                    .accessibilityLabel("Departure delay " + label)
                    .lineLimit(1)
            }
        }
    }
}

private struct DirectionsTimelineSegment: View {
    @Environment(\.colorScheme) private var colorScheme
    let leg: DirectionsLeg
    let trailing: Bool
    let progress: Double?
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                if !(trailing && leg.street) { LegModeIcon(leg: leg, preview: true) }
                Canvas { context, size in
                    if leg.street {
                        // Round dots match the Android timeline's walk/bike connector.
                        let radius: CGFloat = 1.5, spacing: CGFloat = 7
                        var x = radius
                        while x + radius <= size.width {
                            let dot = Path(ellipseIn: CGRect(x: x - radius, y: size.height / 2 - radius, width: radius * 2, height: radius * 2))
                            context.fill(dot, with: .color(leg.railColor(for: colorScheme)))
                            x += spacing
                        }
                    } else {
                        var line = Path()
                        line.move(to: CGPoint(x: 0, y: size.height / 2))
                        line.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                        context.stroke(line, with: .color(leg.railColor(for: colorScheme)), lineWidth: 2)
                        if let progress {
                            let x = 4 + CGFloat(progress) * max(0, size.width - 8)
                            let dot = Path(ellipseIn: CGRect(x: x - 4, y: size.height / 2 - 4, width: 8, height: 8))
                            context.fill(dot, with: .color(leg.railColor(for: colorScheme)))
                            context.stroke(dot, with: .color(Color(uiColor: .systemBackground)), lineWidth: 1.5)
                        }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                if trailing && leg.street { LegModeIcon(leg: leg, preview: true) }
            }.frame(height: 22)
            if leg.street {
                Text("\(Int(ceil(leg.seconds / 60)))′")
                    .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            } else { leg.journeyBadge(compact: true) }
            Spacer(minLength: 0)
        }.padding(.trailing, 4).clipped().foregroundStyle(Color.primary)
    }
}

func directionsDurationLabel(_ seconds: Double) -> String {
    let minutes = Int(ceil(seconds / 60))
    return minutes >= 60 ? JourneyL10n.format("directions_hours_minutes", "%lld h %lld min", Int64(minutes / 60), Int64(minutes % 60)) : JourneyL10n.format("directions_minutes", "%lld min", Int64(minutes))
}

/// Observe native scrolling (including momentum and pointer input), excluding programmatic anchoring.
private struct DirectionsResultsScrollObserver: ViewModifier {
    let onMovement: (CGFloat) -> Void
    @State private var userScrolling = false
    @State private var lastDragTranslation: CGFloat = 0

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .onScrollPhaseChange { _, phase in
                    userScrolling = phase == .interacting || phase == .decelerating
                }
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.contentOffset.y
                } action: { oldOffset, newOffset in
#if DEBUG || SCREENSHOT_AUTOMATION
                    ScreenshotReadiness.shared.recordPlannerScrollOffset(Double(newOffset))
#endif
                    guard userScrolling, abs(newOffset - oldOffset) > 0.5 else { return }
                    onMovement(newOffset - oldOffset)
                }
        } else {
            content.simultaneousGesture(DragGesture().onChanged { gesture in
                let delta = lastDragTranslation - gesture.translation.height
                lastDragTranslation = gesture.translation.height
                if abs(delta) > 0.5 { onMovement(delta) }
            }.onEnded { _ in lastDragTranslation = 0 })
        }
    }
}

private struct JourneyBoundsKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// Every row stretches its rail to its measured height, including wrapped station names.
private struct DirectionsConnectionRow<Content: View>: View {
    var color: Color = .primary
    var time = ""
    var delaySeconds: Int64? = nil
    var platform: String? = nil
    var pearl = false
    var first = false
    var last = false
    var dotted = false
    var ended = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(time).font(.system(size: 14, weight: .bold)).monospacedDigit()
                if let delay = delaySeconds, let label = directionsDelayLabel(delay) {
                    Text(label)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(delay > 0 ? Color.orange : Color.secondary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .frame(width: 60, alignment: .trailing).opacity(ended ? 0.7 : 1)
            Color.clear.frame(width: 20)
            content().frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 3)
            if let platform, !platform.isEmpty {
                Text(platform).font(.caption).frame(maxWidth: 48, alignment: .trailing)
                    .accessibilityLabel("Platform \(platform)")
            }
        }.fixedSize(horizontal: false, vertical: true).frame(minHeight: 28)
        .background {
            Canvas { context, size in
                // 60-point time column + 8-point spacing + half the 20-point rail column.
                let x: CGFloat = 78
                // With a second-line delay, the pearl stays aligned with the
                // ACTUAL time on the first line, not the entire stacked clock.
                let markerY: CGFloat = delaySeconds == nil ? size.height / 2 : 10
                var path = Path()
                path.move(to: CGPoint(x: x, y: first ? markerY : 0))
                path.addLine(to: CGPoint(x: x, y: last ? markerY : size.height))
                context.stroke(path, with: .color(color.opacity(ended ? 0.7 : 1)), style: StrokeStyle(lineWidth: 2, dash: dotted ? [2, 4] : []))
                if pearl {
                    context.fill(Path(ellipseIn: CGRect(x: x - 4, y: markerY - 4, width: 8, height: 8)), with: .color(color.opacity(ended ? 0.7 : 1)))
                }
            }
        }
    }
}

private struct DirectionsJourneyEndpoint: View {
    let name: String
    let first: Bool
    var ended = false
    var body: some View {
        DirectionsConnectionRow(pearl: true, first: first, last: !first, ended: ended) {
            Text(name).font(.body.bold())
        }
        .padding(.horizontal, 12).padding(.vertical, 4)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct DirectionsLegView: View {
    let leg: DirectionsLeg
    var ended = false
    var transfer: JourneyTransferFocus? = nil
    var onOpenTransfer: ((JourneyTransferFocus) -> Void)? = nil
    @EnvironmentObject private var navigator: viewObject
    @State private var expanded = false
    @Environment(\.colorScheme) private var colorScheme
    private var rail: Color { leg.railColor(for: colorScheme) }
    private var shortenStation: Bool {
        let names = [leg.from?.name] + (leg.intermediateStops ?? []).map(\.name) + [leg.to?.name]
        return [0, 1, 2].contains(leg.routeType ?? -1) && names.allSatisfy { $0?.hasSuffix(" Station") == true }
    }
    private func stationName(_ name: String?) -> String {
        let name = name ?? ""
        return shortenStation ? String(name.dropLast(8)) : name
    }
    var body: some View {
        VStack(spacing: 0) {
            if leg.street {
                DirectionsConnectionRow(color: rail, time: directionsDurationLabel(leg.seconds), dotted: true, ended: ended) {
                    HStack(spacing: 6) {
                        LegModeIcon(leg: leg)
                        Text(directionsDistance(leg).map { directionsFormattedDistance($0) } ?? "Distance unavailable")
                        if let transfer, let onOpenTransfer {
                            Button { onOpenTransfer(transfer) } label: {
                                Label(JourneyL10n.string("directions_open_transfer_map", "Open transfer map"), systemImage: "map").font(.caption)
                            }
                        }
                    }
                }
            } else {
                endpoint(leg.from, time: leg.departureCurrentTime, platform: leg.fromPlatform,
                    event: leg.departureEvent, first: true)
                if leg.cancelled == true {
                    DirectionsConnectionRow(color: rail, ended: ended) {
                        Label("Cancelled", systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                    }
                }
                DirectionsConnectionRow(color: rail, ended: ended) {
                    HStack(spacing: 6) {
                        LegModeIcon(leg: leg)
                        leg.journeyBadge(compact: false)
                        if !leg.isNationalRail, let trip = leg.displayTrainNumber { Text(trip).bold() }
                    }
                }
                if let headsign = leg.headsign ?? leg.routeLongName, !headsign.isEmpty {
                    DirectionsConnectionRow(color: rail, ended: ended) { Text(headsign).font(.subheadline) }
                }
                if let trip = leg.singleTripInfo {
                    DirectionsConnectionRow(color: rail, ended: ended) {
                        Button {
                            navigator.push(.singleTrip(chateauID: trip.chateauID, tripID: trip.tripID,
                                routeID: trip.routeID, startTime: trip.startTime, startDate: trip.startDate,
                                vehicleID: trip.vehicleID, routeType: trip.routeType, journeySegment: trip.journeySegment))
                        } label: {
                            HStack(spacing: 2) {
                                Text("Trip info")
                                Image(systemName: "chevron.right").accessibilityHidden(true)
                            }
                            .font(.subheadline)
                            .frame(minHeight: 40)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(colorScheme == .dark
                            ? Color(red: 0.58, green: 0.77, blue: 0.99)
                            : Color(red: 0.11, green: 0.31, blue: 0.85))
                    }
                }
                let stops = leg.intermediateStops ?? []
                DirectionsConnectionRow(color: rail, ended: ended) {
                    if stops.isEmpty {
                        Text("0 stops · \(directionsDurationLabel(leg.seconds))").font(.subheadline)
                    } else {
                        Button { withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() } } label: {
                            HStack {
                                Text("\(stops.count) stops · \(directionsDurationLabel(leg.seconds))")
                                Spacer()
                                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            }.font(.subheadline).frame(minHeight: 32)
                        }.buttonStyle(.plain).accessibilityLabel(expanded ? "Hide stops" : "Show stops")
                            .accessibilityValue("\(stops.count) stops · \(directionsDurationLabel(leg.seconds))")
                    }
                }
                if expanded {
                    ForEach(stops.indices, id: \.self) { index in
                        let stop = stops[index]
                        let event = stop.serviceDeparture ?? stop.serviceArrival
                        DirectionsConnectionRow(color: rail,
                            time: directionsClock(event?.effectiveTime ?? stop.departure ?? stop.arrival ?? stop.scheduledDeparture ?? stop.scheduledArrival,
                                timezone: stop.timezone ?? leg.from?.timezone),
                            delaySeconds: event?.delaySeconds, pearl: true, ended: ended) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(stationName(stop.name)).font(.subheadline)
                                    .strikethrough(stop.notServicedStop == true)
                                if stop.notServicedStop == true {
                                    Text("Not serviced").font(.caption2).foregroundStyle(.red)
                                }
                                if let quay = stop.estimatedQuay ?? stop.plannedQuay {
                                    Text("Platform " + quay).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                endpoint(leg.to, time: leg.arrivalCurrentTime, platform: leg.toPlatform,
                    event: leg.arrivalEvent, first: false)
            }
        }
        .foregroundStyle(Color.primary)
        .padding(.horizontal, 12).padding(.vertical, 4)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(leg.street ? Color.primary.opacity(0.15) : .clear))
    }
    private func endpoint(
        _ point: DirectionsPoint?, time: String?, platform: String?,
        event: DirectionsEventTime?, first: Bool
    ) -> some View {
        DirectionsConnectionRow(color: rail, time: directionsClock(time, timezone: point?.timezone),
            delaySeconds: event?.delaySeconds,
            platform: point?.estimatedQuay ?? point?.plannedQuay ?? platform ?? point?.platformCode ?? point?.platform,
            pearl: true, first: first, last: !first, ended: ended) {
            VStack(alignment: .leading, spacing: 2) {
                Text(stationName(point?.name)).font(.body.weight(.medium))
                    .strikethrough(point?.notServicedStop == true)
                if point?.notServicedStop == true {
                    Text("Not serviced").font(.caption2).foregroundStyle(.red)
                }
            }
        }
    }
}

extension DirectionsLeg {
    var systemImage: String {
        switch mode.uppercased() {
        case "WALK": return "figure.walk"
        case "BIKE", "BICYCLE": return "bicycle"
        case "BUS": return "bus.fill"
        case "FERRY": return "ferry.fill"
        default: return "tram.fill"
        }
    }
    var badge: some View { routeBadge() }
    @ViewBuilder func journeyBadge(compact: Bool) -> some View {
        if isNationalRail {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 3) {
                    if railLogo != nil {
                        NationalRailAgencyLabel(agencyID: railAgencyID, agencyName: agencyName, compact: compact, showsName: false)
                    }
                    if let number = displayTrainNumber {
                        Text(number).font(compact ? .caption2.bold() : .body.bold()).lineLimit(1)
                    }
                }
                if railShowsRouteName {
                    routeBadge(compact: compact)
                } else if !compact || railLogo == nil {
                    Text(railOperatorName ?? L10n.string("Rail"))
                        .font(compact ? .caption2 : .subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }.accessibilityElement(children: .combine)
        } else {
            routeBadge(compact: compact)
        }
    }
    func routeBadge(compact: Bool = false) -> some View {
        func label(_ value: String?) -> String? {
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
            return compact ? value
                .replacingOccurrences(of: "(?i)(?:\\s+\\b(?:line|branch))+$", with: "", options: .regularExpression) : value
        }
        return TransitRouteBadge(shortName: label(routeShortName) ?? (isNationalRail ? label(routeLongName) : nil) ?? (label(routeLongName) == nil ? label(routeId) : nil), longName: label(routeLongName),
            colorHex: routeColor, textColorHex: routeTextColor, chateauID: chateau, compact: compact)
    }
    func railColor(for scheme: ColorScheme) -> Color {
        if street { return .secondary }
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        uiColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let brightness = 0.2126 * red + 0.7152 * green + 0.0722 * blue
        return (scheme == .light && brightness > 0.85) || (scheme == .dark && brightness < 0.2) ? .primary : color
    }
    var color: Color { Color(uiColor: uiColor) }
    var uiColor: UIColor {
        let value = (routeColor ?? "").replacingOccurrences(of: "#", with: "")
        guard value.count == 6, let hex = UInt32(value, radix: 16) else { return street ? .systemGray : .systemBlue }
        return UIColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}
