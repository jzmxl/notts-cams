import MapKit
import SwiftUI

// What the widgets load and draw. It is shared so that the app can show them on a test screen.

// MARK: Loading

enum Load {
    static func picture(_ camera: Camera) async -> (image: UIImage, taken: Date?)? {
        guard let (data, answer) = try? await URLSession.shared.data(from: camera.picture()), (answer as? HTTPURLResponse)?.statusCode == 200,
              let cg = UIImage(data: data)?.cgImage else { return nil }
        if camera.source == .highways && cg.width < 400 { return nil }
        let bar = camera.source == .nottinghamshire ? 21 : 0
        guard let inside = cg.cropping(to: CGRect(x: 0, y: bar, width: cg.width, height: cg.height - bar * 2)) else { return nil }
        // Widgets get little memory, so keep the picture small.
        let scale = min(1, 700 / Double(inside.width)), size = CGSize(width: Double(inside.width) * scale, height: Double(inside.height) * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in UIImage(cgImage: inside).draw(in: CGRect(origin: .zero, size: size)) }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return (small, (answer as? HTTPURLResponse)?.value(forHTTPHeaderField: "Last-Modified").flatMap(f.date))
    }

    static func trip(_ choice: String?, from: String?, to: String?) async -> Trip? {
        if let from, let to, !from.isEmpty, !to.isEmpty, let a = await find(from), let b = await find(to) { return Trip(name: "\(a.name) to \(b.name)", stops: [a, b]) }
        guard var trip = Store.trips.first(where: { $0.id.uuidString == choice }) ?? Store.trips.last else { return nil }
        if let here: Spot = Store.read("here") { for i in trip.stops.indices where trip.stops[i].isHere { trip.stops[i].spot = here } }
        return trip.stops.contains { $0.spot.lat == 0 } ? nil : trip
    }

    private static func find(_ text: String) async -> Stop? {
        let ask = MKLocalSearch.Request()
        ask.naturalLanguageQuery = text
        ask.region = .init(center: .init(latitude: 53.05, longitude: -1.12), span: .init(latitudeDelta: 0.7, longitudeDelta: 0.7))
        guard let hit = try? await MKLocalSearch(request: ask).start().mapItems.first else { return nil }
        return Stop(name: text, detail: "", spot: Spot(hit.placemark.coordinate))
    }

    static func seconds(_ trip: Trip) async -> Double? {
        guard let found = try? await Journey.routes(trip.stops) else { return nil }
        let s = found.reduce(0) { $0 + $1.expectedTravelTime }
        Usual.note(s, for: trip.stops)
        return s
    }

    static func camera(_ id: String?) async -> CameraEntry {
        let hearts: [String] = Store.read("favourites") ?? []
        guard let c = Store.cameras.first(where: { $0.id == id ?? hearts.first ?? "2" }) else { return CameraEntry(date: .now) }
        let shot = await picture(c)
        let rated = Store.ratings[c.id]
        return CameraEntry(date: .now, camera: c, image: shot?.image, taken: shot?.taken ?? .now, busy: rated?.fresh(15) == true ? rated?.busy : nil)
    }

    static func entry(_ choice: String?, from: String?, to: String?) async -> TripEntry {
        guard let trip = await trip(choice, from: from, to: to) else { return TripEntry(date: .now) }
        let seconds = await seconds(trip)
        let ids: [String] = Store.read("along \(trip.id.uuidString)") ?? []
        let all = Dictionary(Store.cameras.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), ratings = Store.ratings
        let along = ids.compactMap { all[$0] }.map { c in (camera: c, busy: ratings[c.id]?.fresh() == true ? ratings[c.id]?.busy : nil) }
        return TripEntry(date: .now, trip: trip, seconds: seconds, usual: seconds.flatMap { Usual.words($0, for: trip.stops) }, along: along)
    }
}

// MARK: Entries

struct CameraEntry  {
    let date: Date
    var camera: Camera?
    var image: UIImage?
    var taken: Date?
    var busy: Busy?
}

struct TripEntry  {
    let date: Date
    var trip: Trip?
    var seconds: Double?
    var usual: String?
    /// The cameras along the trip, in order, with what the app last made of them.
    var along: [(camera: Camera, busy: Busy?)] = []
    var picture: CameraEntry?
}

// MARK: Drawing

enum Ink {
    static let text = Color(red: 0.086, green: 0.125, blue: 0.169)
    static let dim = Color(red: 0.29, green: 0.345, blue: 0.4)
    static let red = Color(red: 0.66, green: 0.11, blue: 0.11)
    static func font(_ size: CGFloat, _ cut: String = "Bold") -> Font { .custom("Figtree-\(cut)", size: size) }
}

extension Busy {
    // The three differ in lightness as well as colour.
    var fill: Color {
        switch self {
        case .quiet: Color(red: 0.804, green: 0.933, blue: 0.867)
        case .steady: Color(red: 1, green: 0.761, blue: 0.278)
        case .busy: Color(red: 0.659, green: 0.11, blue: 0.11)
        }
    }
    var ink: Color {
        switch self {
        case .quiet: Color(red: 0.043, green: 0.29, blue: 0.204)
        case .steady: Color(red: 0.227, green: 0.145, blue: 0)
        case .busy: .white
        }
    }
}

struct PictureCard: View {
    let entry: CameraEntry
    let title: String
    let line: String
    let size: CGFloat

    var body: some View {
        Color.clear
            .overlay(alignment: .bottom) {
                HStack(alignment: .center, spacing: 6) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(Ink.font(size)).lineLimit(2).minimumScaleFactor(0.75)
                        Text(line).font(Ink.font(12, "Medium")).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 0)
                    if let busy = entry.busy {
                        Text(busy.rawValue.capitalized).font(Ink.font(12)).lineLimit(1).fixedSize().padding(.horizontal, 6).padding(.vertical, 4)
                            .foregroundStyle(busy.ink).background(busy.fill, in: .rect(cornerRadius: 6))
                    }
                }
                .foregroundStyle(.white).padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 10)
                .background(.black.opacity(0.74))
            }
    }
}

struct PictureBack: View {
    let entry: CameraEntry
    var body: some View {
        if let image = entry.image {
            Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
        } else {
            ZStack { Color(white: 0.22); Image(systemName: "video.slash").font(.title2).foregroundStyle(.white.opacity(0.7)) }
        }
    }
}

extension CameraEntry {
    var line: String { image == nil ? "No picture right now" : taken?.formatted(date: .omitted, time: .shortened) ?? "" }
}

extension TripEntry {
    var minutes: String { seconds.map { Journey.time($0) } ?? "No route time" }
    var link: URL? { trip.flatMap { URL(string: "nottscams://trip/\($0.id.uuidString)") } }
    var title: String { trip?.name ?? "Save a trip in the app first" }
    var line: String { trip == nil ? "Or hold this widget to type one" : [minutes, usual?.lowercased()].compactMap(\.self).joined(separator: ", ") }
}

struct TripTime: View {
    let entry: TripEntry
    let small: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if entry.trip == nil {
                Text("Save a trip in the app first").font(Ink.font(16))
                Spacer(minLength: 4)
                Text("Or hold this widget, tap Edit Widget and type two addresses.").font(Ink.font(13, "Medium")).foregroundStyle(Ink.dim)
            } else if small {
                Text(entry.trip?.name ?? "").font(Ink.font(15)).lineLimit(2)
                Spacer(minLength: 4)
                big(38)
                Text(under).font(Ink.font(13, "Medium")).foregroundStyle(Ink.dim).lineLimit(2).minimumScaleFactor(0.8)
            } else {
                HStack(alignment: .firstTextBaseline) {
                    Text(entry.trip?.name ?? "").font(Ink.font(17)).lineLimit(2)
                    Spacer(minLength: 8)
                    big(28)
                }
                Spacer(minLength: 4)
                if !entry.along.isEmpty { dots }
                Spacer(minLength: 4)
                Text(busy ?? under).font(Ink.font(14, "SemiBold")).lineLimit(2).minimumScaleFactor(0.8)
            }
        }
        .foregroundStyle(Ink.text).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func big(_ size: CGFloat) -> some View {
        Text(entry.minutes).font(Ink.font(entry.seconds == nil ? 17 : size)).lineLimit(1).minimumScaleFactor(0.6)
    }

    private var under: String { [entry.usual, "at \(entry.date.formatted(date: .omitted, time: .shortened))"].compactMap(\.self).joined(separator: ", ") }

    private var busy: String? {
        let names = entry.along.filter { $0.busy == .busy }.map(\.camera.title)
        return names.isEmpty ? nil : "Busy at \(names.prefix(2).joined(separator: names.count > 2 ? ", " : " and "))" + (names.count > 2 ? " and \(names.count - 2) more" : "")
    }

    private var dots: some View {
        HStack(spacing: 0) {
            let some = Array(entry.along.prefix(16).enumerated())
            ForEach(some, id: \.offset) { i, one in
                if i > 0 { Spacer(minLength: 0) }
                Circle().fill(one.busy?.fill ?? .white).stroke(Ink.text, lineWidth: 1.5).frame(width: 13, height: 13)
            }
        }
        .background { Rectangle().fill(Color(red: 0.62, green: 0.7, blue: 0.77)).frame(height: 3).padding(.horizontal, 6) }
        .accessibilityHidden(true)
    }
}
