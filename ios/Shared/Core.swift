import Foundation

// Everything here is plain Swift so that test/run.sh can check it on Linux.

struct Spot: Codable, Hashable {
    var lat: Double
    var lon: Double

    func metres(to other: Spot) -> Double {
        let x = (other.lon - lon) * 111_320 * cos((lat + other.lat) / 2 * .pi / 180)
        let y = (other.lat - lat) * 111_200
        return (x * x + y * y).squareRoot()
    }
}

struct Camera: Codable, Hashable, Identifiable {
    let id: String
    let name: String
    let spot: Spot

    /// The council writes either "A Road / B Road" or "Nickname (A Road / B Road)".
    var title: String {
        guard let open = name.firstIndex(of: "("), open > name.startIndex else { return name }
        return name[..<open].trimmingCharacters(in: .whitespaces)
    }
    var roads: String? {
        guard let open = name.firstIndex(of: "("), open > name.startIndex else { return nil }
        let rest = name[name.index(after: open)...]
        return rest.hasSuffix(")") ? String(rest.dropLast()) : String(rest)
    }
    var area: String {
        switch source {
        case .nottinghamshire: Place.nearest(to: spot)
        case .derbyshire: "Derbyshire"
        case .highways: "Motorways and trunk roads"
        }
    }

    enum Source { case nottinghamshire, derbyshire, highways }
    /// Plain numbers are Nottinghamshire's own. Others carry a letter: "d38" and "n63918".
    var source: Source { id.hasPrefix("n") ? .highways : id.hasPrefix("d") ? .derbyshire : .nottinghamshire }

    func picture(at time: Date = .now) -> URL {
        let stamp = Int(time.timeIntervalSince1970)
        return switch source {
        case .nottinghamshire: URL(string: "https://data.nottinghamtravelwise.org.uk/images\(id).jpg?t=\(stamp)")!
        case .derbyshire: URL(string: "https://apps.derbyshire.gov.uk/external-assets/images/traffic-cameras/originals/\(id.dropFirst())_cam1.jpg?t=\(stamp)")!
        case .highways: URL(string: "https://public.highwaystrafficcameras.co.uk/cctvpublicaccess/images/\(id.dropFirst()).jpg?t=\(stamp)")!
        }
    }

    var credit: String {
        switch source {
        case .nottinghamshire: "Nottingham Travelwise"
        case .derbyshire: "Derbyshire County Council"
        case .highways: "National Highways traffic management camera. Crown copyright."
        }
    }

    func matches(_ query: String) -> Bool {
        let hay = "\(name) \(area) \(id)".folded
        return query.folded.split(separator: " ").allSatisfy { hay.contains($0) }
    }
}

private extension String {
    /// Lower case, no accents or apostrophes, and "Rd" the same as "Road".
    var folded: String {
        var s = folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
        s.removeAll { "'’.".contains($0) }
        let same = ["rd": "road", "st": "street", "ln": "lane", "blvd": "boulevard", "ave": "avenue", "dr": "drive"]
        return s.split { !$0.isLetter && !$0.isNumber }.map { same[String($0)] ?? String($0) }.joined(separator: " ")
    }
}

enum Council {
    static let list = URL(string: "https://maps164.nottinghamcity.gov.uk/server/rest/services/Core_services/Crime_and_Safety/MapServer/2/query?where=TYPE%3D2&outFields=CAMERA_NO,LOCATION&returnGeometry=true&outSR=4326&geometryPrecision=5&f=json")!

    static func cameras(from data: Data) throws -> [Camera] {
        struct Answer: Decodable {
            struct Feature: Decodable {
                struct Attributes: Decodable { let CAMERA_NO: String?; let LOCATION: String? }
                struct Geometry: Decodable { let x: Double; let y: Double }
                let attributes: Attributes
                let geometry: Geometry?
            }
            let features: [Feature]
        }
        var seen = Set<String>()
        return try JSONDecoder().decode(Answer.self, from: data).features.compactMap { f in
            guard let id = f.attributes.CAMERA_NO?.trimmingCharacters(in: .whitespaces), let g = f.geometry,
                  !id.isEmpty, id.allSatisfy(\.isNumber), seen.insert(id).inserted else { return nil }
            return Camera(id: id, name: tidy(f.attributes.LOCATION ?? "Camera \(id)"), spot: Spot(lat: g.y, lon: g.x))
        }
    }

    static func tidy(_ name: String) -> String {
        var s = name.replacingOccurrences(of: "\"", with: "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for (a, b) in [("( ", "("), (" )", ")"), (",)", ")"), ("Rd/", "Rd /"), ("Road/", "Road /")] { s = s.replacingOccurrences(of: a, with: b) }
        // One nickname has brackets of its own: "(Watermill) (Kingsmill Road / Coxmoor Road)".
        if s.hasPrefix("("), let close = s.firstIndex(of: ")") { s.remove(at: close); s.removeFirst() }
        return s
    }
}

enum Derbyshire {
    static let cameras: [Camera] = [
        ("34", "Whitwell A619", 53.295708, -1.196501), ("35", "Tideswell A623 (Anchor Inn)", 53.283431, -1.762374),
        ("37", "Monyash A515", 53.193789, -1.808410), ("38", "Alfreton A61", 53.110981, -1.394590),
        ("11466", "Willington A5132", 52.852539, -1.570000), ("12318", "Hulland Ward A517", 53.019457, -1.614444),
        ("11467", "Brimington A619", 53.252248, -1.411111), ("46", "Cat and Fiddle A537", 53.245156, -2.000752),
    ].map { Camera(id: "d\($0.0)", name: $0.1, spot: Spot(lat: $0.2, lon: $0.3)) }
}

/// trafficcameras.uk says where National Highways' cameras are, and lists incidents on its roads.
/// It is free for apps in personal use, so ask for small areas, keep the answers, and credit it.
enum TrafficCamerasUK {
    static let page = URL(string: "https://trafficcameras.uk")!

    static func cameras(near s: Spot, miles: Int, road: String? = nil) -> URL { ask("cameras", s, miles, road) }
    static func incidents(near s: Spot, miles: Int) -> URL { ask("incidents", s, miles, nil) }

    private static func ask(_ what: String, _ s: Spot, _ miles: Int, _ road: String?) -> URL {
        let lat = String(format: "%.3f", s.lat), lon = String(format: "%.3f", s.lon)
        return URL(string: "https://trafficcameras.uk/api/v1/\(what)?lat=\(lat)&lng=\(lon)&radius_miles=\(miles)" + (road.map { "&road=\($0)" } ?? ""))!
    }

    static func cameras(from data: Data) throws -> [Camera] {
        struct Answer: Decodable {
            struct One: Decodable { let operator_name: String?; let road: String?; let source: String?; let latitude: Double; let longitude: Double }
            let cameras: [One]
        }
        return try JSONDecoder().decode(Answer.self, from: data).cameras.compactMap { c in
            // Only National Highways serves its own live pictures, under the number in the name: "M1 63918 J25 - J24A".
            guard c.source == "National Highways", let name = c.operator_name, let m = name.firstMatch(of: #/\b(\d{5})\b/#) else { return nil }
            let place = name[m.range.upperBound...].split(whereSeparator: \.isWhitespace).joined(separator: " ")
                .replacing(#/\s*-\s*/#, with: " to ")
            return Camera(id: "n\(m.1)", name: "\(c.road ?? "") \(place)".trimmingCharacters(in: .whitespaces), spot: Spot(lat: c.latitude, lon: c.longitude))
        }
    }

    static func incidents(from data: Data) throws -> [Incident] {
        struct Answer: Decodable {
            struct One: Decodable {
                let type: String; let road: String?; let description: String?; let full_closure: Bool?
                let latitude: Double?; let longitude: Double?; let ends_at: String?
            }
            let incidents: [One]
        }
        return try JSONDecoder().decode(Answer.self, from: data).incidents.compactMap { i in
            guard let lat = i.latitude, let lon = i.longitude else { return nil }
            let words = i.description ?? i.type
            let kind: Incident.Kind = i.full_closure == true ? .closed : i.type == "Roadworks" ? .roadworks
                : words.localizedCaseInsensitiveContains("accident") || words.localizedCaseInsensitiveContains("collision") ? .accident : .other
            // Drop the parts the app shows in its own words.
            let short = words.replacing(#/\s*From \d\d:\d\d on .*$/#, with: "").replacing("Currently Active", with: "").trimmingCharacters(in: .whitespaces)
            return Incident(id: "h \(lat) \(lon) \(short.prefix(60))", kind: kind, road: i.road ?? "", detail: short, line: [Spot(lat: lat, lon: lon)],
                            ends: i.ends_at.flatMap { ISO8601DateFormatter().date(from: $0) }, delay: nil, reach: 300)
        }
    }
}

/// Local roads. Needs the person's own free key.
enum TomTom {
    static func incidents(around line: [Spot], key: String) -> URL? {
        guard let s = line.map(\.lat).min(), let n = line.map(\.lat).max(), let w = line.map(\.lon).min(), let e = line.map(\.lon).max() else { return nil }
        var c = URLComponents(string: "https://api.tomtom.com/traffic/services/5/incidentDetails")!
        let box = [w - 0.004, s - 0.003, e + 0.004, n + 0.003].map { String(format: "%.4f", $0) }.joined(separator: ",")
        c.queryItems = [
            .init(name: "key", value: key), .init(name: "bbox", value: box), .init(name: "language", value: "en-GB"), .init(name: "timeValidityFilter", value: "present"),
            .init(name: "fields", value: "{incidents{geometry{type,coordinates},properties{id,iconCategory,magnitudeOfDelay,events{description},endTime,from,to,delay,roadNumbers}}}"),
        ]
        return c.url
    }

    static func incidents(from data: Data) throws -> [Incident] {
        struct Answer: Decodable {
            struct One: Decodable {
                struct Shape: Decodable {
                    let spots: [Spot]
                    enum Keys: CodingKey { case coordinates }
                    init(from d: Decoder) throws {
                        let c = try d.container(keyedBy: Keys.self)
                        let all = try (try? c.decode([[Double]].self, forKey: .coordinates)) ?? [c.decode([Double].self, forKey: .coordinates)]
                        spots = all.compactMap { $0.count > 1 ? Spot(lat: $0[1], lon: $0[0]) : nil }
                    }
                }
                struct Properties: Decodable {
                    struct Event: Decodable { let description: String? }
                    let id: String?; let iconCategory: Int?; let events: [Event]?; let endTime: String?
                    let from: String?; let to: String?; let delay: Double?; let roadNumbers: [String]?
                }
                let geometry: Shape; let properties: Properties
            }
            let incidents: [One]
        }
        return try JSONDecoder().decode(Answer.self, from: data).incidents.compactMap { i in
            let p = i.properties
            let kind: Incident.Kind
            switch p.iconCategory {
            case 1: kind = .accident
            case 7: kind = .lane
            case 8: kind = .closed
            case 9: kind = .roadworks
            // The map and the pictures already show ordinary queues.
            case 6: return nil
            default: kind = .other
            }
            let what = (p.events ?? []).compactMap(\.description).joined(separator: ", ")
            let place = [p.from, p.to].compactMap { $0 }.filter { !$0.isEmpty }
            let detail = [what, place.count == 2 && place[0] != place[1] ? "\(place[0]) to \(place[1])" : place.first].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". ")
            guard !i.geometry.spots.isEmpty else { return nil }
            return Incident(id: "t \(p.id ?? detail)", kind: kind, road: p.roadNumbers?.first ?? "", detail: detail, line: i.geometry.spots,
                            ends: p.endTime.flatMap { ISO8601DateFormatter().date(from: $0) }, delay: p.delay, reach: 25)
        }
    }
}

struct Incident: Codable, Hashable, Identifiable {
    enum Kind: String, Codable { case accident, closed, lane, roadworks, other }
    let id: String
    let kind: Kind
    let road: String
    let detail: String
    let line: [Spot]
    let ends: Date?
    /// Seconds.
    let delay: Double?
    /// How close to the route it has to be, in metres. Some sources only give a rough point.
    let reach: Double

    var name: String {
        switch kind { case .accident: "Accident"; case .closed: "Road closed"; case .lane: "Lane closed"; case .roadworks: "Roadworks"; case .other: "Incident" }
    }
    var title: String { road.isEmpty ? name : "\(name) on the \(road)" }

    /// "1 accident, 2 roadworks"
    static func summary(_ all: [Incident]) -> String {
        [(Kind.accident, "accident", "accidents"), (.closed, "closure", "closures"), (.lane, "lane closed", "lanes closed"),
         (.roadworks, "roadworks", "roadworks"), (.other, "incident", "incidents")].compactMap { kind, one, many in
            let n = all.filter { $0.kind == kind }.count
            return n == 0 ? nil : "\(n) \(n == 1 ? one : many)"
        }.joined(separator: ", ")
    }
}

/// A camera the route goes past, and how far along the route it is.
struct Passed: Hashable {
    let camera: Camera
    let along: Double
    let away: Double
}

enum Route {
    /// Cameras stand at the kerb, so on the test routes the ones you pass are all within 45 m of the line
    /// and the ones on the next street over start at about 53 m.
    static let reach = 50.0

    static func passed(_ cameras: [Camera], on line: [Spot], within reach: Double = reach) -> [Passed] {
        guard line.count > 1 else { return [] }
        let pad = reach / 60_000
        let south = line.map(\.lat).min()! - pad, north = line.map(\.lat).max()! + pad
        let west = line.map(\.lon).min()! - pad, east = line.map(\.lon).max()! + pad
        return cameras.compactMap { cam -> Passed? in
            let c = cam.spot
            guard (south...north).contains(c.lat), (west...east).contains(c.lon) else { return nil }
            let kx = 111_320 * cos(c.lat * .pi / 180), ky = 111_200.0
            var best = Double.infinity, at = 0.0, gone = 0.0
            var x1 = (line[0].lon - c.lon) * kx, y1 = (line[0].lat - c.lat) * ky
            for p in line.dropFirst() {
                let x2 = (p.lon - c.lon) * kx, y2 = (p.lat - c.lat) * ky
                let dx = x2 - x1, dy = y2 - y1, long = (dx * dx + dy * dy).squareRoot()
                let t = long == 0 ? 0 : min(1, max(0, -(x1 * dx + y1 * dy) / (long * long)))
                let away = ((x1 + t * dx) * (x1 + t * dx) + (y1 + t * dy) * (y1 + t * dy)).squareRoot()
                if away < best { best = away; at = gone + t * long }
                gone += long
                x1 = x2; y1 = y2
            }
            return best <= reach ? Passed(camera: cam, along: at, away: best) : nil
        }
        .sorted { ($0.along, $0.away) < ($1.along, $1.away) }
    }

    /// One list per leg. A camera that several legs pass is only shown the first time.
    static func perLeg(_ cameras: [Camera], legs: [[Spot]]) -> [[Passed]] {
        var seen = Set<String>()
        return legs.map { passed(cameras, on: $0).filter { seen.insert($0.camera.id).inserted } }
    }

    /// Where along the line each incident is met. A stretch counts if any of it lies on the route for a while,
    /// so that works on a road the route only crosses are left out.
    static func met(_ incidents: [Incident], on line: [Spot]) -> [(incident: Incident, along: Double)] {
        incidents.compactMap { i -> (Incident, Double)? in
            let near = i.line.compactMap { nearest(to: $0, on: line, within: i.reach) }
            guard let first = near.min(by: { $0.along < $1.along }) else { return nil }
            if i.line.count > 1 {
                let own = zip(i.line, i.line.dropFirst()).reduce(0) { $0 + $1.0.metres(to: $1.1) }
                let shared = near.map(\.along).max()! - first.along
                guard shared > min(40, own * 0.6) else { return nil }
            }
            return (i, first.along)
        }
        .sorted { $0.1 < $1.1 }.map { (incident: $0.0, along: $0.1) }
    }

    static func nearest(to s: Spot, on line: [Spot], within reach: Double) -> (along: Double, away: Double)? {
        let hit = passed([Camera(id: "", name: "", spot: s)], on: line, within: reach).first
        return hit.map { ($0.along, $0.away) }
    }

    /// Points along the line, for asking about the area around each.
    static func samples(_ line: [Spot], every step: Double, most: Int) -> [Spot] {
        guard var last = line.first else { return [] }
        var out = [last], gone = 0.0
        for p in line.dropFirst() {
            gone += last.metres(to: p)
            last = p
            if gone >= step { out.append(p); gone = 0 }
        }
        return Array(out.prefix(most))
    }

    /// Road numbers such as A52 or M1, in the order they are mentioned.
    static func numbers(in text: [String]) -> [String] {
        var out: [String] = []
        for t in text {
            for m in t.matches(of: #/\b[AMB]\d{1,4}(\(M\))?/#) where !out.contains(String(m.0)) { out.append(String(m.0)) }
        }
        return out
    }
}

/// A vehicle's place in a picture, as fractions of its width and height.
struct Box: Codable, Hashable {
    var x, y, w, h: Double
    init(x: Double, y: Double, w: Double, h: Double) { self.x = x; self.y = y; self.w = w; self.h = h }
    init(from d: Decoder) throws {
        var c = try d.unkeyedContainer()
        x = try c.decode(Double.self); y = try c.decode(Double.self); w = try c.decode(Double.self); h = try c.decode(Double.self)
    }
    func encode(to e: Encoder) throws { var c = e.unkeyedContainer(); for v in [x, y, w, h] { try c.encode(v) } }

    func overlap(_ o: Box) -> Double {
        let i = max(0, min(x + w, o.x + o.w) - max(x, o.x)) * max(0, min(y + h, o.y + o.h) - max(y, o.y))
        return i == 0 ? 0 : i / (w * h + o.w * o.h - i)
    }
}

enum Busy: String, Codable, Comparable {
    case quiet, steady, busy
    var word: String { rawValue.capitalized }
    private var rank: Int { self == .quiet ? 0 : self == .steady ? 1 : 2 }
    static func < (a: Busy, b: Busy) -> Bool { a.rank < b.rank }
}

/// What a day of watching each camera showed: where vehicles are parked, and how many it usually sees.
struct Learned: Codable {
    var parked: [Box]
    var usual: Double

    /// The same vehicle found twice counts once, and parked ones not at all.
    static func count(_ found: [(box: Box, sure: Double)], parked: [Box]) -> Int {
        var kept: [Box] = []
        for f in found.sorted(by: { $0.sure > $1.sure }) where !kept.contains(where: { $0.overlap(f.box) > 0.5 }) { kept.append(f.box) }
        return kept.filter { b in !parked.contains { $0.overlap(b) > 0.55 } }.count
    }

    /// A wide view sees more vehicles on an ordinary day, so it takes more to call it busy.
    /// After dark distant vehicles are missed, so it takes fewer to call it busy, and a low count proves nothing.
    static func rate(_ count: Int, usual: Double, motorway: Bool, dark: Bool = false) -> Busy? {
        let n = Double(count) / (dark ? 0.7 : 1)
        if n >= max(motorway ? 22 : 9, usual * 1.6) { return .busy }
        return n >= max(motorway ? 9 : 4, usual * 0.8) ? .steady : dark ? nil : .quiet
    }
}

/// Whether the sun is down in Nottinghamshire, to within a few minutes.
enum Sun {
    static func down(_ at: Date) -> Bool {
        let days = at.timeIntervalSince1970 / 86_400 - 10_957.5, r = Double.pi / 180
        let mean = (357.529 + 0.98560028 * days) * r
        let long = (280.459 + 0.98564736 * days + 1.915 * sin(mean) + 0.02 * sin(2 * mean)) * r, tilt = 23.439 * r
        let up = atan2(cos(tilt) * sin(long), cos(long)), north = asin(sin(tilt) * sin(long))
        let turn = (280.46062 + 360.98564737 * days - 1.15) * r - up
        let height = asin(sin(52.95 * r) * sin(north) + cos(52.95 * r) * cos(north) * cos(turn))
        return height < -2 * r
    }
}

/// Whether a camera has been getting busier, from the counts of its recent pictures, oldest first.
enum Trend: String {
    case busier = "Getting busier", clearing = "Clearing", same = "About the same"
    init?(_ counts: [Int]) {
        guard counts.count >= 4 else { return nil }
        let half = counts.count / 2
        let mean = { (a: ArraySlice<Int>) in Double(a.reduce(0, +)) / Double(a.count) }
        let before = mean(counts.prefix(half)), after = mean(counts.suffix(half))
        self = after > before * 1.3 + 1 ? .busier : after < before * 0.75 - 1 ? .clearing : .same
    }
}

/// A camera with no picture sends either a flat grey notice or plain black, so the lower part has no detail.
enum Blank {
    static func isBlank(grey: [UInt8]) -> Bool {
        guard let low = grey.min(), let high = grey.max() else { return true }
        return high - low < 14
    }
}

struct Place {
    let name: String
    let spot: Spot
    static func nearest(to s: Spot) -> String {
        all.min { $0.spot.metres(to: s) < $1.spot.metres(to: s) }!.name
    }
    private init(_ name: String, _ lat: Double, _ lon: Double) { self.name = name; spot = Spot(lat: lat, lon: lon) }

    static let all: [Place] = [
        .init("City centre", 52.954, -1.150), .init("Radford", 52.961, -1.176), .init("Lenton", 52.948, -1.180), .init("Dunkirk", 52.938, -1.184), .init("Wilford", 52.925, -1.161), .init("Sherwood", 52.981, -1.150),
        .init("Bulwell", 53.000, -1.196), .init("Basford", 52.979, -1.172), .init("Clifton", 52.908, -1.184), .init("Wollaton", 52.953, -1.215),
        .init("Bilborough", 52.968, -1.218), .init("Aspley", 52.973, -1.196), .init("St Ann's", 52.963, -1.136), .init("Sneinton", 52.950, -1.127),
        .init("The Meadows", 52.941, -1.148), .init("West Bridgford", 52.929, -1.128), .init("Beeston", 52.927, -1.214), .init("Chilwell", 52.917, -1.238),
        .init("Stapleford", 52.929, -1.272), .init("Toton", 52.909, -1.262), .init("Bramcote", 52.940, -1.245), .init("Arnold", 53.003, -1.128),
        .init("Mapperley", 52.983, -1.119), .init("Carlton", 52.967, -1.090), .init("Colwick", 52.954, -1.086), .init("Gedling", 52.977, -1.078),
        .init("Burton Joyce", 52.987, -1.036), .init("Nuthall", 52.995, -1.236), .init("Kimberley", 52.997, -1.258), .init("Eastwood", 53.018, -1.304),
        .init("Hucknall", 53.038, -1.205), .init("Gamston", 52.930, -1.100), .init("Edwalton", 52.910, -1.115), .init("Ruddington", 52.893, -1.150),
        .init("Tollerton", 52.905, -1.093), .init("Radcliffe on Trent", 52.947, -1.040), .init("Bingham", 52.951, -0.953), .init("Cropwell", 52.921, -0.985),
        .init("Kirkby-in-Ashfield", 53.100, -1.245), .init("Sutton-in-Ashfield", 53.126, -1.262), .init("Mansfield", 53.144, -1.197),
        .init("Mansfield Woodhouse", 53.165, -1.192), .init("Rainworth", 53.118, -1.118), .init("Ravenshead", 53.087, -1.162),
        .init("Newark", 53.076, -0.809), .init("Southwell", 53.078, -0.956), .init("Ollerton", 53.200, -1.018), .init("Rufford", 53.175, -1.035),
        .init("Worksop", 53.303, -1.124), .init("Retford", 53.322, -0.943), .init("Blyth", 53.378, -1.062), .init("Harworth", 53.420, -1.068),
        .init("Warsop", 53.204, -1.152), .init("Calverton", 53.037, -1.083), .init("Rempstone", 52.815, -1.124), .init("Annesley", 53.066, -1.245),
        .init("Selston", 53.070, -1.300), .init("Burntstump", 53.055, -1.125), .init("Daybrook", 52.996, -1.142), .init("Clipstone", 53.168, -1.115),
        .init("Farnsfield", 53.103, -1.035), .init("Lowdham", 53.012, -1.003),
    ]
}
