import MapKit
import SwiftUI

/// A traffic map with the pictures underneath.
struct MapLook: View {
    @Environment(Model.self) private var model
    @Environment(\.style) private var style
    @Environment(\.show) private var show
    @State private var position = MapCameraPosition.region(.nottingham)
    @State private var inView: [Camera] = []
    @State private var query = ""

    var body: some View {
        if model.tab == .saved {
            VStack(spacing: 0) {
                saved
                Bar()
            }
        } else {
            map
                .safeAreaInset(edge: .top, spacing: 0) { VStack(spacing: 0) { top }.padding(.horizontal, 12).padding(.top, 4) }
                .safeAreaInset(edge: .bottom, spacing: 0) { drawer }
                .onChange(of: lines, initial: true) { frame() }
                .onChange(of: model.tab) { frame() }
                .onChange(of: query) { search() }
        }
    }

    private var onRoute: Bool { model.tab == .route }
    private var strip: [Camera] { onRoute ? model.routeCameras : inView }
    private var lines: Int { model.legs.reduce(0) { $0 + $1.line.count } }

    /// Tapping empty map, or a list being replaced, clears a selection. Keep the last camera instead.
    private var pick: Binding<String?> { Binding { model.picked } set: { if let id = $0 { model.picked = id } } }

    // MARK: Map

    private var map: some View {
        Map(position: $position, selection: pick) {
            UserAnnotation()
            if onRoute {
                // See-through, so that the traffic colours show inside the line.
                ForEach(model.legs) { leg in
                    MapPolyline(coordinates: leg.line).stroke(style.accent.opacity(0.4), style: StrokeStyle(lineWidth: 13, lineCap: .round, lineJoin: .round))
                }
                ForEach(model.legs) { leg in
                    Marker(leg.to.name, systemImage: "flag.fill", coordinate: leg.to.spot.point).tint(style.text)
                }
            }
            if onRoute {
                ForEach(model.legs) { leg in
                    ForEach(leg.incidents) { i in
                        Annotation("", coordinate: place(of: i, on: leg), anchor: .center) {
                            Button { show(.incidents) } label: { Warning(kind: i.incident.kind).frame(width: 34, height: 31) }
                                .buttonStyle(.plain).accessibilityLabel(i.incident.title)
                        }
                    }
                }
            }
            ForEach(strip) { c in
                Annotation("", coordinate: c.spot.point, anchor: .center) {
                    Pin(camera: c, on: model.picked == c.id)
                }
                .tag(c.id)
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll, showsTraffic: true))
        .mapControls { MapCompass(); MapScaleView() }
        .onMapCameraChange(frequency: .onEnd) { now in look(at: now.region) }
    }

    /// Where the route meets it, as some sources only give a rough point.
    private func place(of met: Leg.Met, on leg: Leg) -> CLLocationCoordinate2D {
        var gone = 0.0
        for (a, b) in zip(leg.line, leg.line.dropFirst()) {
            gone += Spot(a).metres(to: Spot(b))
            if gone >= met.along { return b }
        }
        return leg.to.spot.point
    }

    /// Lists the cameras inside the map, nearest the middle first.
    private func look(at r: MKCoordinateRegion) {
        guard !onRoute, query.isEmpty else { return }
        let mid = Spot(r.center)
        inView = Array(model.cameras.filter {
            abs($0.spot.lat - mid.lat) < r.span.latitudeDelta / 2 && abs($0.spot.lon - mid.lon) < r.span.longitudeDelta / 2
        }
        .sorted { $0.spot.metres(to: mid) < $1.spot.metres(to: mid) }.prefix(80))
        if !inView.contains(where: { $0.id == model.picked }) { model.picked = inView.first?.id }
    }

    private func search() {
        guard !query.isEmpty else { return frame() }
        inView = Array(model.cameras.filter { $0.matches(query) }.prefix(80))
        model.picked = inView.first?.id
        if let r = MKCoordinateRegion(around: inView.map(\.spot.point)) { withAnimation { position = .region(r) } }
    }

    private func frame() {
        if onRoute {
            if let r = MKCoordinateRegion(around: model.legs.flatMap(\.line)) { withAnimation { position = .region(r) } }
            if !model.routeCameras.contains(where: { $0.id == model.picked }) { model.picked = model.routeCameras.first?.id }
        } else {
            withAnimation { position = .region(.nottingham) }
            look(at: .nottingham)
        }
    }

    // MARK: Top card

    @ViewBuilder private var top: some View {
        if !onRoute {
            SearchField(prompt: "Road or place", text: $query)
                .background { RoundedRectangle(cornerRadius: style.radius).fill(.white).shadow(color: .black.opacity(0.18), radius: 5, y: 2) }
        } else if model.stops.count > 1 {
            HStack(spacing: 8) {
                Button { show(.edit) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.tripName).font(style.font(16, .bold)).lineLimit(1)
                        Text(model.plan == .ready ? model.summary : "Tap to edit").font(style.font(14)).foregroundStyle(style.dim).lineLimit(2)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityHint("Edits the route")
                Button { show(.search(replacing: nil)) } label: {
                    Text("Add stop").font(style.font(15, .bold)).foregroundStyle(style.accent).padding(.horizontal, 13).frame(minHeight: 46)
                        .background(style.accent.opacity(0.12), in: .rect(cornerRadius: 12))
                }
                .buttonStyle(.plain)
            }
            .padding(6).padding(.leading, 10)
            .background { RoundedRectangle(cornerRadius: 16).fill(.white).shadow(color: .black.opacity(0.18), radius: 5, y: 2) }
            if let alerts = model.alerts {
                Button { if !model.incidents.isEmpty { show(.incidents) } } label: {
                    HStack {
                        Text(alerts).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        if !model.incidents.isEmpty { Image(systemName: "chevron.right").font(.footnote.weight(.bold)) }
                    }
                    .font(style.font(15, .semi)).foregroundStyle(.white).padding(.horizontal, 14).frame(minHeight: 44)
                    .background(style.text, in: .rect(cornerRadius: 12)).contentShape(.rect)
                }
                .buttonStyle(.plain).padding(.top, 6)
            }
        }
    }

    // MARK: Pictures

    private var drawer: some View {
        VStack(spacing: 0) {
            if onRoute && !model.hasCameras {
                RouteNote()
            } else if strip.isEmpty {
                Text(query.isEmpty ? "No cameras in this part of the map" : "No cameras match that").font(style.font(16)).foregroundStyle(style.dim).padding(28)
            } else {
                pictures
            }
            Bar()
        }
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 20, topTrailingRadius: 20).fill(.white)
                .shadow(color: .black.opacity(0.14), radius: 7, y: -2).ignoresSafeArea(edges: .bottom)
        }
    }

    private var index: Int { strip.firstIndex { $0.id == model.picked } ?? 0 }

    @ViewBuilder private var pictures: some View {
        let now = strip[index]
        Color.clear.aspectRatio(2.16, contentMode: .fit).overlay {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(strip) { c in
                        Button { show(.camera(c)) } label: {
                            Picture(camera: c).clipShape(.rect(cornerRadius: 14)).padding(.horizontal, 10)
                        }
                        .buttonStyle(.plain).containerRelativeFrame([.horizontal, .vertical])
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging).scrollIndicators(.hidden)
            .scrollPosition(id: pick)
        }
        .padding(.top, 10)

        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(now.title).font(style.font(17, .bold)).lineLimit(1).minimumScaleFactor(0.8)
                HStack(spacing: 4) {
                    Text(onRoute ? "Camera \(index + 1) of \(strip.count)," : "\(now.area),")
                    Counted(camera: now)
                }
                .font(style.font(14)).foregroundStyle(style.dim).lineLimit(1)
            }
            Spacer(minLength: 4)
            step(-1, "chevron.left", "Previous camera")
            step(1, "chevron.right", "Next camera")
        }
        .padding(.leading, 16).padding(.trailing, 10).padding(.vertical, 6)

        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 6) {
                    ForEach(strip) { c in
                        Button { withAnimation { model.picked = c.id } } label: {
                            Picture(camera: c, small: true, tag: .dot).frame(width: 76, height: 48).clipShape(.rect(cornerRadius: 9))
                                .overlay { if c.id == now.id { RoundedRectangle(cornerRadius: 9).strokeBorder(style.accent, lineWidth: 3) } }
                        }
                        .buttonStyle(.plain).id(c.id)
                    }
                }
                .padding(.horizontal, 10)
            }
            .scrollIndicators(.hidden).frame(height: 50)
            .onChange(of: now.id, initial: true) { withAnimation { reader.scrollTo(now.id, anchor: .center) } }
        }
        .padding(.bottom, 4)
    }

    private func step(_ by: Int, _ icon: String, _ label: String) -> some View {
        let to = index + by
        return Button { withAnimation { model.picked = strip[to].id } } label: {
            Image(systemName: icon).font(.system(size: 16, weight: .bold)).frame(width: 46, height: 46)
                .foregroundStyle(by > 0 ? .white : style.text)
                .background(by > 0 ? style.accent : style.ground, in: .rect(cornerRadius: 12))
        }
        .buttonStyle(.plain).disabled(!strip.indices.contains(to)).opacity(strip.indices.contains(to) ? 1 : 0.35)
        .accessibilityLabel(label)
    }

    // MARK: Saved

    private var saved: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                Text("Saved").font(style.font(28, .bold))
                SavedTrips()
                Text("Cameras").font(style.font(20, .bold))
                if model.favourites.isEmpty { NoFavourites() }
                ForEach(model.favouriteCameras) { c in
                    Button { show(.camera(c)) } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            Picture(camera: c).aspectRatio(2.05, contentMode: .fit)
                            HStack {
                                Text(c.title).font(style.font(17, .bold)).lineLimit(1)
                                Spacer()
                                Taken(camera: c).font(style.font(14)).foregroundStyle(style.dim)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 11)
                        }
                        .background(.white).clipShape(.rect(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
        }
    }
}

private struct Pin: View {
    let camera: Camera
    let on: Bool
    @Environment(\.style) private var style
    var body: some View {
        let busy = Pictures.shared.feed(camera).rated?.busy
        Circle().fill(busy?.fill ?? .white)
            .stroke(on ? style.accent : style.text, lineWidth: on ? 5 : 2.5)
            .frame(width: on ? 25 : 16, height: on ? 25 : 16)
            .padding(8).contentShape(.circle)
            .accessibilityLabel([camera.name, busy?.word].compactMap(\.self).joined(separator: ", "))
    }
}

extension MKCoordinateRegion {
    static let nottingham = MKCoordinateRegion(center: .init(latitude: 52.952, longitude: -1.158), span: .init(latitudeDelta: 0.05, longitudeDelta: 0.05))

    /// Fits all the points with some room around them.
    init?(around points: [CLLocationCoordinate2D]) {
        guard let s = points.map(\.latitude).min(), let n = points.map(\.latitude).max(),
              let w = points.map(\.longitude).min(), let e = points.map(\.longitude).max() else { return nil }
        self.init(center: .init(latitude: (s + n) / 2, longitude: (w + e) / 2),
                  span: .init(latitudeDelta: max(0.012, (n - s) * 1.25), longitudeDelta: max(0.012, (e - w) * 1.25)))
    }
}
