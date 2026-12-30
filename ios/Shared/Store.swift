import CoreLocation
import MapKit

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

/// How busy a camera was when the app last looked.
struct Rated: Codable, Hashable {
    var count: Int
    var busy: Busy
    var at: Date
    func fresh(_ minutes: Double = 30) -> Bool { Date.now.timeIntervalSince(at) < minutes * 60 }
}

/// Files that the app writes and the widgets read.
enum Store {
    /// Signing often renames the app group, so ask the signature which one it was given.
    static let shared: URL? = {
        #if targetEnvironment(simulator)
        let u = URL(fileURLWithPath: "/tmp/nottscams")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
        #else
        var ids = ["group.uk.co.jzmxl.nottscams"]
        if let p = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"), let d = try? Data(contentsOf: p),
           let a = d.range(of: Data("<?xml".utf8)), let b = d.range(of: Data("</plist>".utf8)),
           let l = try? PropertyListSerialization.propertyList(from: d.subdata(in: a.lowerBound..<b.upperBound), format: nil) as? [String: Any],
           let e = l["Entitlements"] as? [String: Any], let g = e["com.apple.security.application-groups"] as? [String] {
            ids = g.filter { $0.contains("nottscams") } + g + ids
        }
        return ids.lazy.compactMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }.first
        #endif
    }()

    static let folder: URL = {
        let own = URL.applicationSupportDirectory
        try? FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        return shared ?? own
    }()

    static func read<T: Decodable>(_ name: String, _ type: T.Type = T.self) -> T? {
        (try? Data(contentsOf: folder.appending(path: "\(name).json"))).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
    static func write<T: Encodable>(_ value: T, _ name: String) {
        try? JSONEncoder().encode(value).write(to: folder.appending(path: "\(name).json"), options: .atomic)
    }

    static let council: [Camera] = {
        guard let u = Bundle.main.url(forResource: "cameras", withExtension: "json"), let d = try? Data(contentsOf: u) else { return [] }
        return (try? Council.cameras(from: d)) ?? []
    }()

    /// Every camera that can be picked for a widget.
    static var cameras: [Camera] { council + Derbyshire.cameras + (read("highways") ?? []) }
    static var trips: [Trip] { read("trips") ?? [] }
    static var ratings: [String: Rated] { read("ratings") ?? [:] }
}

/// Journey times seen before, so that "slower than usual" means something.
enum Usual {
    struct Seen: Codable { var at: Date; var seconds: Double }

    static func key(_ stops: [Stop]) -> String {
        stops.map { $0.isHere ? "here" : String(format: "%.3f,%.3f", $0.spot.lat, $0.spot.lon) }.joined(separator: " ")
    }

    static func note(_ seconds: Double, for stops: [Stop]) {
        guard !stops.contains(where: \.isHere) else { return }
        var all: [String: [Seen]] = Store.read("times") ?? [:]
        var mine = all[key(stops)] ?? []
        if let last = mine.last, Date.now.timeIntervalSince(last.at) < 600 { return }
        mine.append(Seen(at: .now, seconds: seconds))
        all[key(stops)] = Array(mine.suffix(300))
        Store.write(all, "times")
    }

    /// The middle time seen within an hour and a half of now, on the same kind of day.
    static func seconds(for stops: [Stop], at now: Date = .now) -> Double? {
        let all: [String: [Seen]] = Store.read("times") ?? [:]
        let c = Calendar.current
        let minute = { (d: Date) in c.component(.hour, from: d) * 60 + c.component(.minute, from: d) }
        let like = (all[key(stops)] ?? []).filter {
            let gap = abs(minute($0.at) - minute(now))
            return c.isDateInWeekend($0.at) == c.isDateInWeekend(now) && min(gap, 1440 - gap) <= 90 && now.timeIntervalSince($0.at) > 3600
        }.map(\.seconds).sorted()
        return like.count >= 5 ? like[like.count / 2] : nil
    }

    static func words(_ seconds: Double, for stops: [Stop]) -> String? {
        guard let usual = self.seconds(for: stops) else { return nil }
        let gap = Int(((seconds - usual) / 60).rounded())
        return gap == 0 ? "As usual" : gap > 0 ? "\(gap) min slower than usual" : "\(-gap) min quicker than usual"
    }
}

enum Journey {
    static func routes(_ points: [Stop]) async throws -> [MKRoute] {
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
        return found
    }

    static func time(_ s: Double) -> String {
        let m = max(1, Int((s / 60).rounded()))
        return m < 60 ? "\(m) min" : "\(m / 60) hr \(m % 60) min"
    }
}

extension MKPolyline {
    var points2D: [CLLocationCoordinate2D] {
        var out = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: pointCount)
        getCoordinates(&out, range: NSRange(location: 0, length: pointCount))
        return out
    }
}
