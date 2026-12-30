import BackgroundTasks
import CoreLocation
import MapKit
import SwiftUI
import WidgetKit

struct Leg: Identifiable {
    let id: Int
    let to: Stop
    let line: [CLLocationCoordinate2D]
    var cameras: [Passed]
    var incidents: [Met] = []
    let seconds: Double
    let metres: Double
    let roads: [String]

    struct Met: Identifiable, Hashable {
        let incident: Incident
        let along: Double
        var id: String { incident.id }
    }
    enum Item: Identifiable {
        case camera(Camera), incident(Incident)
        var id: String { switch self { case .camera(let c): c.id; case .incident(let i): i.id } }
    }
    /// Cameras and incidents together, in the order they are reached.
    var items: [Item] {
        (cameras.map { ($0.along, Item.camera($0.camera)) } + incidents.map { ($0.along, Item.incident($0.incident)) })
            .sorted { $0.0 < $1.0 }.map(\.1)
    }
}

enum Page: String { case route, all, saved }

@MainActor @Observable
final class Model {
    enum Plan: Equatable { case idle, working, ready, failed(String) }

    private var council: [Camera] = []
    private var highways: [Camera] = [] { didSet { Store.write(highways, "highways") } }
    var cameras: [Camera] { council + Derbyshire.cameras + (motorways ? highways : []) }
    private(set) var stops: [Stop] = [] { didSet { save(stops, "stops") } }
    private(set) var legs: [Leg] = []
    private(set) var plan = Plan.idle
    private(set) var trips: [Trip] = [] { didSet { save(trips, "trips"); Store.write(trips, "trips") } }
    private(set) var favourites: [String] = [] { didSet { save(favourites, "favourites"); Store.write(favourites, "favourites") } }
    private(set) var recents: [Stop] = [] { didSet { save(recents, "recents") } }
    var look: Look { didSet { UserDefaults.standard.set(look.rawValue, forKey: "look") } }
    var tab = Page.route
    /// National Highways only allows its pictures for private use, so the person turns them on.
    var motorways: Bool {
        didSet {
            UserDefaults.standard.set(motorways, forKey: "motorways")
            if motorways { Task { await findHighways(near: Self.localMotorway); replan() } } else { replan() }
        }
    }
    var tomtomKey: String { didSet { Secret.save(tomtomKey, "tomtom"); replan() } }
    /// Opened by a widget or a link.
    var opened: Camera?
    /// The camera picked on the current screen, shared so that it survives changing look.
    var picked: String?

    let locator = Locator()
    private var planned = Date.distantPast
    private var job: Task<Void, Never>?

    init() {
        let d = UserDefaults.standard
        look = Look(rawValue: d.string(forKey: "look") ?? "") ?? .map
        motorways = d.bool(forKey: "motorways")
        tomtomKey = Secret.read("tomtom")
        tab = Page(rawValue: d.string(forKey: "tab") ?? "") ?? .route
        council = Store.council
        if let data = try? Data(contentsOf: Self.copy), let newer = try? Council.cameras(from: data), newer.count > 100 { council = newer }
        highways = Store.read("highways") ?? []
        stops = load("stops") ?? []
        trips = load("trips") ?? []
        favourites = load("favourites") ?? []
        recents = load("recents") ?? []
        if d.bool(forKey: "testTrip") {
            stops = [Stop(name: "Theatre Square", detail: "Nottingham", spot: Spot(lat: 52.9551, lon: -1.1505)),
                     Stop(name: "Queen's Medical Centre", detail: "Derby Road, Nottingham", spot: Spot(lat: 52.9437, lon: -1.1857)),
                     Stop(name: "Clifton", detail: "Green Lane, Nottingham", spot: Spot(lat: 52.9065, lon: -1.1885))]
            trips = [Trip(name: "City to Clifton", stops: stops)]
            favourites = ["2", "20", "56"]
        }
        Store.write(trips, "trips")
        Store.write(favourites, "favourites")
    }

    // MARK: Cameras

    var routeCameras: [Camera] { legs.flatMap(\.cameras).map(\.camera) }
    var incidents: [Incident] { legs.flatMap(\.incidents).map(\.incident) }
    /// Cameras on the route that are busy in their latest picture.
    var busySpots: [Camera] { routeCameras.filter { Pictures.shared.feed($0).rated?.busy == .busy } }
    var favouriteCameras: [Camera] { favourites.compactMap(camera) }
    func camera(_ id: String) -> Camera? { cameras.first { $0.id == id } }
    func isFavourite(_ c: Camera) -> Bool { favourites.contains(c.id) }
    func toggleFavourite(_ c: Camera) {
        if let i = favourites.firstIndex(of: c.id) { favourites.remove(at: i) } else { favourites.append(c.id) }
    }

    private static let copy = URL.applicationSupportDirectory.appending(path: "cameras.json")

    /// The council adds cameras now and then, so fetch its list once a day.
    func refreshList() async {
        let day = UserDefaults.standard.double(forKey: "listed")
        guard Date.now.timeIntervalSince1970 - day > 86_400,
              let (data, _) = try? await URLSession.shared.data(from: Council.list),
              let new = try? Council.cameras(from: data), new.count > 100 else { return }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? data.write(to: Self.copy)
        UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: "listed")
        council = new
    }

    // MARK: Motorways

    private static let localMotorway = [Spot(lat: 52.86, lon: -1.29), Spot(lat: 52.92, lon: -1.29), Spot(lat: 52.985, lon: -1.24), Spot(lat: 53.05, lon: -1.29), Spot(lat: 53.12, lon: -1.33), Spot(lat: 53.18, lon: -1.32)]
    @ObservationIgnored private var asked: [String: Date] = Store.read("asked") ?? [:]

    /// Asks where the cameras around each point are. An area is only asked about once a week.
    private func findHighways(near spots: [Spot]) async {
        var found = highways
        for s in spots {
            let key = String(format: "%.1f %.1f", s.lat, s.lon)
            if let last = asked[key], Date.now.timeIntervalSince(last) < 7 * 86_400 { continue }
            guard let (data, answer) = try? await URLSession.shared.data(from: TrafficCamerasUK.cameras(near: s, miles: 6)),
                  (answer as? HTTPURLResponse)?.statusCode == 200, let new = try? TrafficCamerasUK.cameras(from: data) else { return }
            asked[key] = .now
            let ids = Set(new.map(\.id))
            found = found.filter { !ids.contains($0.id) } + new
        }
        guard found != highways else { return }
        highways = found
        Store.write(asked, "asked")
    }

    // MARK: Incidents

    @ObservationIgnored private var answers: [URL: (at: Date, incidents: [Incident])] = [:]

    private func incidents(on lines: [[Spot]]) async -> [Incident] {
        var asks: [(URL, (Data) throws -> [Incident])] = []
        let whole = lines.flatMap { $0 }
        for s in Route.samples(whole, every: 22_000, most: 6) { asks.append((TrafficCamerasUK.incidents(near: s, miles: 10), TrafficCamerasUK.incidents)) }
        if !tomtomKey.isEmpty {
            for line in lines.flatMap({ Self.pieces($0, metres: 50_000) }).prefix(6) {
                if let u = TomTom.incidents(around: line, key: tomtomKey) { asks.append((u, TomTom.incidents)) }
            }
        }
        var all: [Incident] = [], seen = Set<String>()
        if UserDefaults.standard.bool(forKey: "testIncident") {
            all = [Incident(id: "test", kind: .roadworks, road: "A52", detail: "Test roadworks for a screenshot, one lane closed", line: [Spot(lat: 52.92676, lon: -1.16732)],
                            ends: .now.addingTimeInterval(400_000), delay: 240, reach: 300)]
        }
        for (url, parse) in asks {
            if Task.isCancelled { return [] }
            var got: [Incident] = []
            if let old = answers[url], Date.now.timeIntervalSince(old.at) < 300 {
                got = old.incidents
            } else if let (data, answer) = try? await URLSession.shared.data(from: url), (answer as? HTTPURLResponse)?.statusCode == 200, let new = try? parse(data) {
                got = new
                answers[url] = (.now, new)
            }
            all += got.filter { seen.insert($0.id).inserted }
        }
        return all
    }

    private static func pieces(_ line: [Spot], metres: Double) -> [[Spot]] {
        var out: [[Spot]] = [[]], gone = 0.0
        for p in line {
            if let last = out[out.count - 1].last { gone += last.metres(to: p) }
            out[out.count - 1].append(p)
            if gone > metres { out.append([p]); gone = 0 }
        }
        return out.filter { $0.count > 1 }
    }

    // MARK: Route

    var seconds: Double { legs.reduce(0) { $0 + $1.seconds } }
    var metres: Double { legs.reduce(0) { $0 + $1.metres } }

    func add(_ stop: Stop, replacing old: Stop.ID? = nil) {
        if let i = stops.firstIndex(where: { $0.id == old }) {
            stops[i] = stop
        } else {
            // The first address is somewhere to go, so the trip starts from the phone.
            if stops.isEmpty && !stop.isHere { stops.append(.here()) }
            stops.append(stop)
        }
        if !stop.isHere {
            recents.removeAll { $0.name == stop.name && $0.detail == stop.detail }
            recents = [stop] + recents.prefix(7)
        }
        changed()
    }

    func move(from: IndexSet, to: Int) { stops.move(fromOffsets: from, toOffset: to); changed() }
    func remove(_ at: IndexSet) { stops.remove(atOffsets: at); changed() }
    func turnRound() { stops.reverse(); changed() }
    func clear() { stops = []; changed() }

    func open(_ trip: Trip) { stops = trip.stops; tab = .route; changed() }
    func saveTrip(named name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        trips.append(Trip(name: clean.isEmpty ? (stops.last?.name ?? "Trip") : clean, stops: stops))
    }
    func remove(_ trip: Trip) { trips.removeAll { $0.id == trip.id } }

    private func changed() {
        picked = nil
        legs = []
        replan()
    }

    /// Traffic moves on, so work out the times again when the app comes back after a while.
    func freshen() {
        if stops.count > 1, Date.now.timeIntervalSince(planned) > 300 { replan() }
    }

    func replan() {
        job?.cancel()
        guard stops.count > 1 else { plan = .idle; return }
        plan = .working
        job = Task {
            do {
                let new = try await work()
                try Task.checkCancellation()
                legs = new
                planned = .now
                plan = .ready
                if picked == nil || !routeCameras.contains(where: { $0.id == picked }) { picked = routeCameras.first?.id }
                Usual.note(seconds, for: stops)
                if let trip = trips.first(where: { $0.stops == stops }) { Store.write(routeCameras.map(\.id), "along \(trip.id.uuidString)") }
                await addMore(to: new.map { $0.line.map { Spot($0) } })
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                // A failed refresh keeps the route that is already on screen.
                plan = legs.isEmpty ? .failed(Self.words(for: error)) : .ready
            }
        }
    }

    /// Motorway cameras and incidents take longer to find, so they join a route that is already on screen.
    private func addMore(to lines: [[Spot]]) async {
        let long = metres > 25_000 || legs.contains { $0.roads.contains { $0.hasPrefix("M") } }
        if motorways && long {
            await findHighways(near: Route.samples(lines.flatMap { $0 }, every: 14_000, most: 12))
            guard !Task.isCancelled else { return }
            let all = cameras
            let passed = await Task.detached { Route.perLeg(all, legs: lines) }.value
            guard !Task.isCancelled, passed.count == legs.count else { return }
            for i in legs.indices { legs[i].cameras = passed[i] }
        }
        let found = await incidents(on: lines)
        guard !Task.isCancelled, !found.isEmpty, lines.count == legs.count else { return }
        var seen = Set<String>()
        for i in legs.indices {
            legs[i].incidents = Route.met(found, on: lines[i]).filter { seen.insert($0.incident.id).inserted }.map { Leg.Met(incident: $0.incident, along: $0.along) }
        }
    }

    private func work() async throws -> [Leg] {
        var points = stops
        if points.contains(where: \.isHere) {
            let now = try await locator.now()
            for i in points.indices where points[i].isHere { points[i].spot = Spot(now) }
            // For widgets, which cannot ask.
            Store.write(Spot(now), "here")
        }
        let found = try await Journey.routes(points)
        let lines = found.map(\.polyline.points2D)
        let all = cameras
        let passed = await Task.detached { Route.perLeg(all, legs: lines.map { $0.map { Spot($0) } }) }.value
        return found.indices.map { i in
            let numbers = Route.numbers(in: found[i].steps.map(\.instructions) + [found[i].name])
            return Leg(id: i, to: points[i + 1], line: lines[i], cameras: passed[i], seconds: found[i].expectedTravelTime, metres: found[i].distance,
                roads: numbers.isEmpty ? [found[i].name] : numbers)
        }
    }

    private static func words(for error: Error) -> String {
        if let e = error as? Locator.Problem { return e.text }
        if let e = error as? MKError, e.code == .directionsNotFound || e.code == .placemarkNotFound { return "No driving route found between those places." }
        if let e = error as? MKError, e.code == .loadingThrottled { return "Too many routes at once. Wait a minute, then try again." }
        return "Couldn't work out the route. Check your connection and try again."
    }

    // MARK: In the background

    static let refresh = "uk.co.jzmxl.nottscams.refresh"

    /// iOS decides when this runs. It rates the cameras on the newest saved trips, so that the widgets have something to show.
    func backgroundRefresh() async {
        Self.askForRefresh()
        for trip in trips.suffix(2) {
            var points = trip.stops
            if let here: Spot = Store.read("here") { for i in points.indices where points[i].isHere { points[i].spot = here } }
            guard !points.contains(where: { $0.spot.lat == 0 }), let found = try? await Journey.routes(points) else { continue }
            Usual.note(found.reduce(0) { $0 + $1.expectedTravelTime }, for: trip.stops)
            let lines = found.map { $0.polyline.points2D.map { Spot($0) } }
            let passed = Route.perLeg(cameras, legs: lines).flatMap { $0 }.map(\.camera)
            Store.write(passed.map(\.id), "along \(trip.id.uuidString)")
            await Pictures.shared.load(Array(passed.prefix(16)))
        }
        Ratings.shared.save()
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func askForRefresh() {
        let ask = BGAppRefreshTaskRequest(identifier: refresh)
        ask.earliestBeginDate = .now.addingTimeInterval(20 * 60)
        try? BGTaskScheduler.shared.submit(ask)
    }

    // MARK: Keeping things

    private func save<T: Encodable>(_ value: T, _ key: String) { UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key) }
    private func load<T: Decodable>(_ key: String) -> T? { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
}

/// Asks the phone where it is, once per question.
@MainActor @Observable
final class Locator: NSObject, CLLocationManagerDelegate {
    enum Problem: Error {
        case refused, lost
        var text: String {
            switch self {
            case .refused: "The app isn't allowed to see your location. Turn it on in Settings, or choose a start address."
            case .lost: "Couldn't find where you are. Try again, or choose a start address."
            }
        }
    }

    private(set) var last: CLLocationCoordinate2D?
    private(set) var allowed = false
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var waiting: [CheckedContinuation<CLLocationCoordinate2D, Error>] = []

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        allowed = [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus)
    }

    func now() async throws -> CLLocationCoordinate2D {
        try await withCheckedThrowingContinuation { c in
            waiting.append(c)
            guard waiting.count == 1 else { return }
            ask()
        }
    }

    private func ask() {
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
        default: finish(.failure(Problem.refused))
        }
    }

    private func finish(_ result: Result<CLLocationCoordinate2D, Error>) {
        let all = waiting
        waiting = []
        all.forEach { $0.resume(with: result) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            allowed = [.authorizedWhenInUse, .authorizedAlways].contains(status)
            if status != .notDetermined && !waiting.isEmpty { ask() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let c = locations.last?.coordinate else { return }
        Task { @MainActor in last = c; finish(.success(c)) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in finish(.failure(Problem.lost)) }
    }
}

/// The TomTom key and the Home Assistant link stay in the iPhone's Keychain.
enum Secret {
    private static func base(_ name: String) -> [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "nottscams", kSecAttrAccount: name] }

    static func read(_ name: String) -> String {
        var q = base(name), out: CFTypeRef?
        q[kSecReturnData] = true
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return "" }
        return String(decoding: d, as: UTF8.self)
    }
    static func save(_ value: String, _ name: String) {
        SecItemDelete(base(name) as CFDictionary)
        guard !value.isEmpty else { return }
        var q = base(name)
        q[kSecValueData] = Data(value.utf8)
        q[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(q as CFDictionary, nil)
    }
}
