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
    var area: String { Place.nearest(to: spot) }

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

    static func picture(_ id: String, at time: Date = .now) -> URL {
        URL(string: "https://data.nottinghamtravelwise.org.uk/images\(id).jpg?t=\(Int(time.timeIntervalSince1970))")!
    }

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
    static func perLeg(_ cameras: [Camera], legs: [[Spot]]) -> [[Camera]] {
        var seen = Set<String>()
        return legs.map { passed(cameras, on: $0).map(\.camera).filter { seen.insert($0.id).inserted } }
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
