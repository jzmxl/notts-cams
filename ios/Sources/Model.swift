import CoreLocation
import MapKit
import SwiftUI

extension Spot {
    var point: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
    init(_ c: CLLocationCoordinate2D) { self.init(lat: c.latitude, lon: c.longitude) }
}

struct Stop: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var detail: String
    var spot: Spot
    /// Follows the phone: its spot is looked up again each time the route is worked out.
    var isHere = false

    static func here(_ spot: Spot = Spot(lat: 0, lon: 0)) -> Stop { Stop(name: "Current location", detail: "", spot: spot, isHere: true) }
}

struct Trip: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var stops: [Stop]
}

struct Leg: Identifiable {
    let id: Int
    let to: Stop
    let line: [CLLocationCoordinate2D]
    let cameras: [Camera]
    let seconds: Double
    let metres: Double
    let roads: [String]
}

enum Page: String { case route, all, saved }

@MainActor @Observable
final class Model {
    enum Plan: Equatable { case idle, working, ready, failed(String) }

    private(set) var cameras: [Camera] = []
    private(set) var stops: [Stop] = [] { didSet { save(stops, "stops") } }
    private(set) var legs: [Leg] = []
    private(set) var plan = Plan.idle
    private(set) var trips: [Trip] = [] { didSet { save(trips, "trips") } }
    private(set) var favourites: [String] = [] { didSet { save(favourites, "favourites") } }
    private(set) var recents: [Stop] = [] { didSet { save(recents, "recents") } }
    var look: Look { didSet { UserDefaults.standard.set(look.rawValue, forKey: "look") } }
    var tab = Page.route
    /// The camera picked on the current screen, shared so that it survives changing look.
    var picked: String?

    let locator = Locator()
    private var planned = Date.distantPast
    private var job: Task<Void, Never>?

    init() {
        let d = UserDefaults.standard
        look = Look(rawValue: d.string(forKey: "look") ?? "") ?? .map
        tab = Page(rawValue: d.string(forKey: "tab") ?? "") ?? .route
        if let own = Bundle.main.url(forResource: "cameras", withExtension: "json"), let data = try? Data(contentsOf: own) {
            cameras = (try? Council.cameras(from: data)) ?? []
        }
        if let data = try? Data(contentsOf: Self.copy), let newer = try? Council.cameras(from: data), newer.count > 100 { cameras = newer }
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
    }

    // MARK: Cameras

    var routeCameras: [Camera] { legs.flatMap(\.cameras) }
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
        cameras = new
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
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                // A failed refresh keeps the route that is already on screen.
                plan = legs.isEmpty ? .failed(Self.words(for: error)) : .ready
            }
        }
    }

    private func work() async throws -> [Leg] {
        var points = stops
        if points.contains(where: \.isHere) {
            let now = try await locator.now()
            for i in points.indices where points[i].isHere { points[i].spot = Spot(now) }
        }
        var found: [MKRoute] = []
        for (a, b) in zip(points, points.dropFirst()) {
            let ask = MKDirections.Request()
            ask.source = MKMapItem(placemark: MKPlacemark(coordinate: a.spot.point))
            ask.destination = MKMapItem(placemark: MKPlacemark(coordinate: b.spot.point))
            ask.transportType = .automobile
            ask.departureDate = .now
            guard let best = try await MKDirections(request: ask).calculate().routes.first else { throw MKError(.directionsNotFound) }
            try Task.checkCancellation()
            found.append(best)
        }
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

    // MARK: Keeping things

    private func save<T: Encodable>(_ value: T, _ key: String) { UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key) }
    private func load<T: Decodable>(_ key: String) -> T? { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
}

extension MKPolyline {
    var points2D: [CLLocationCoordinate2D] {
        var out = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: pointCount)
        getCoordinates(&out, range: NSRange(location: 0, length: pointCount))
        return out
    }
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
