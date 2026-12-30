import SwiftUI

enum Look: String, CaseIterable, Identifiable {
    case sign, map, control
    var id: String { rawValue }
    var name: String {
        switch self { case .sign: "Road sign"; case .map: "Map and film strip"; case .control: "Control room" }
    }
    var about: String {
        switch self {
        case .sign: "Scroll down the road. Big pictures in the order you reach them."
        case .map: "Your route on a live traffic map, with the pictures underneath."
        case .control: "A dark wall of pictures, so you see the whole route at once."
        }
    }
    var style: Style {
        switch self {
        case .sign:
            Style(face: "Overpass", bold: "ExtraBold", ground: .hex(0xE9EBE8), panel: .white, text: .hex(0x15201B), dim: .hex(0x46524C),
                  accent: .hex(0x00603A), onAccent: .white, blank: .hex(0xD5DAD6), warn: .hex(0x8A4B00), radius: 8, scheme: .light)
        case .map:
            Style(face: "Figtree", bold: "Bold", ground: .hex(0xF3F5F7), panel: .white, text: .hex(0x16202B), dim: .hex(0x4A5866),
                  accent: .hex(0x1D4ED8), onAccent: .white, blank: .hex(0xDDE3E9), warn: .hex(0x8A4B00), radius: 14, scheme: .light)
        case .control:
            Style(face: "IBMPlexSansCond", bold: "Bold", ground: .hex(0x0E1211), panel: .hex(0x232A28), text: .hex(0xEEF2F0), dim: .hex(0xAAB3B0),
                  accent: .hex(0xFFB52E), onAccent: .hex(0x1C1300), blank: .hex(0x1A201E), warn: .hex(0xFFB52E), radius: 5, scheme: .dark)
        }
    }
}

struct Style {
    enum Weight { case medium, semi, bold }
    let face: String
    let bold: String
    let ground, panel, text, dim, accent, onAccent, blank, warn: Color
    let radius: CGFloat
    let scheme: ColorScheme

    func font(_ size: CGFloat, _ weight: Weight = .medium) -> Font {
        let cut = switch weight {
        case .medium: "Medium"
        case .semi: face == "Overpass" ? "Bold" : "SemiBold"
        case .bold: bold
        }
        return .custom("\(face)-\(cut)", size: size, relativeTo: size >= 22 ? .title2 : size >= 17 ? .headline : .subheadline)
    }
    /// Overpass sits high in its line, so nudge it down to look centred on buttons.
    var nudge: CGFloat { face == "Overpass" ? 3 : 0 }
}

extension Color {
    static func hex(_ v: UInt32) -> Color {
        Color(red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }
}

extension EnvironmentValues { @Entry var style: Style = Look.map.style }

enum Panel: Identifiable {
    case search(replacing: Stop.ID?), edit, looks, camera(Camera)
    var id: String {
        switch self {
        case .search(let s): "search \(s?.uuidString ?? "")"
        case .edit: "edit"
        case .looks: "looks"
        case .camera(let c): "camera \(c.id)"
        }
    }
}

extension EnvironmentValues { @Entry var show: (Panel) -> Void = { _ in } }

@main
struct NottsCamsApp: App {
    @State private var model = Model()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Root().environment(model)
        }
        .onChange(of: phase, initial: true) { _, now in
            guard now == .active else { return }
            model.freshen()
            Task { await model.refreshList() }
        }
    }
}

struct Root: View {
    @Environment(Model.self) private var model
    @State private var panel: Panel?
    @State private var viewing: Camera?

    var body: some View {
        let style = model.look.style
        Group {
            switch model.look {
            case .sign: SignLook()
            case .map: MapLook()
            case .control: ControlLook()
            }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .foregroundStyle(style.text)
        .background(style.ground.ignoresSafeArea())
        .sheet(item: $panel) { which in
            Group {
                switch which {
                case .search(let old): SearchSheet(replacing: old)
                case .edit: EditSheet()
                case .looks: LooksSheet()
                case .camera: EmptyView()
                }
            }
            .modifier(Dressed(style: model.look.style))
        }
        .fullScreenCover(item: $viewing) { Viewer(first: $0).modifier(Dressed(style: Look.control.style)) }
        .environment(\.show) { want in
            if case .camera(let c) = want { viewing = c } else { panel = want }
        }
        // White status bar text on the green sign.
        .modifier(Dressed(style: style, bar: model.look == .sign ? .dark : nil))
        .task { openForTest() }
    }

    /// The build takes screenshots with these.
    private func openForTest() {
        switch UserDefaults.standard.string(forKey: "testPanel") {
        case "looks": panel = .looks
        case "edit": panel = .edit
        case "search": panel = .search(replacing: nil)
        case "camera": viewing = model.camera("20")
        default: break
        }
    }
}

struct Dressed: ViewModifier {
    let style: Style
    var bar: ColorScheme?
    func body(content: Content) -> some View {
        content
            .environment(\.style, style)
            .environment(\.colorScheme, style.scheme)
            .preferredColorScheme(bar ?? style.scheme)
            .tint(style.accent)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

// MARK: Shared pieces

struct Fill: ButtonStyle {
    enum Kind { case strong, soft }
    var kind = Kind.strong
    var wide = false
    @Environment(\.style) private var style

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(style.font(16, .semi))
            .lineLimit(1).minimumScaleFactor(0.8)
            .padding(.top, style.nudge)
            .padding(.horizontal, 16)
            .frame(maxWidth: wide ? .infinity : nil, minHeight: 46)
            .foregroundStyle(kind == .strong ? style.onAccent : style.text)
            .background(kind == .strong ? style.accent : style.panel, in: .rect(cornerRadius: style.radius))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct IconButton: View {
    let icon: String
    let label: String
    var strong = false
    let action: () -> Void
    @Environment(\.style) private var style

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 17, weight: .semibold)).frame(width: 46, height: 46)
                .foregroundStyle(strong ? style.onAccent : style.text)
                .background(strong ? style.accent : style.panel, in: .rect(cornerRadius: style.radius))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// What the route screen says when there are no cameras to show yet.
struct RouteNote: View {
    @Environment(Model.self) private var model
    @Environment(\.style) private var style
    @Environment(\.show) private var show

    var body: some View {
        VStack(spacing: 14) {
            switch model.plan {
            case .idle:
                Text("Where are you going?").font(style.font(24, .bold))
                Text("Add one or more addresses to see every camera on the way.").font(style.font(16)).foregroundStyle(style.dim)
                Button("Add an address") { show(.search(replacing: nil)) }.buttonStyle(Fill())
            case .working:
                ProgressView()
                Text("Working out the route").font(style.font(16)).foregroundStyle(style.dim)
            case .failed(let why):
                Text(why).font(style.font(17, .semi))
                HStack {
                    Button("Try again") { model.replan() }.buttonStyle(Fill())
                    Button("Edit route") { show(.edit) }.buttonStyle(Fill(kind: .soft))
                }
            case .ready:
                Text("No cameras on this route").font(style.font(20, .bold))
                Text("The cameras only cover Nottingham and Nottinghamshire.").font(style.font(16)).foregroundStyle(style.dim)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(24)
    }
}

extension Model {
    /// Stays true while the times are being refreshed.
    var hasCameras: Bool { !routeCameras.isEmpty }

    var tripName: String {
        guard let first = stops.first, let last = stops.last, stops.count > 1 else { return stops.first?.name ?? "" }
        return "\(first.name) to \(last.name)"
    }

    /// "23 min in traffic now, 9 km, 21 cameras"
    var summary: String {
        let n = routeCameras.count
        return "\(Self.time(seconds)) in traffic now, \(Self.miles(metres)), \(n) camera\(n == 1 ? "" : "s")"
    }
    static func time(_ s: Double) -> String {
        let m = max(1, Int((s / 60).rounded()))
        return m < 60 ? "\(m) min" : "\(m / 60) hr \(m % 60) min"
    }
    static func miles(_ m: Double) -> String { String(format: m < 16_093 ? "%.1f miles" : "%.0f miles", m / 1609.34) }
}

struct SearchField: View {
    let prompt: String
    @Binding var text: String
    var fill: Color?
    @Environment(\.style) private var style

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(style.dim)
            TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(style.dim))
                .font(style.font(17)).autocorrectionDisabled().submitLabel(.search)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(style.dim).frame(width: 32, height: 44) }
                    .buttonStyle(.plain).accessibilityLabel("Clear")
            }
        }
        .foregroundStyle(style.text)
        .padding(.horizontal, 12)
        .frame(minHeight: 46)
        .background(fill ?? style.panel, in: .rect(cornerRadius: style.radius))
    }
}

/// Which of the cameras to list on the All screen.
struct Browse {
    var query = ""
    var area: String?
    var nearest = false

    @MainActor func list(_ model: Model) -> [Camera] {
        var out = model.cameras
        if let area { out = out.filter { $0.area == area } }
        if !query.trimmingCharacters(in: .whitespaces).isEmpty { out = out.filter { $0.matches(query) } }
        if nearest, let me = model.locator.last.map({ Spot($0) }) { return out.sorted { $0.spot.metres(to: me) < $1.spot.metres(to: me) } }
        return out.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

struct BrowseChips: View {
    @Binding var browse: Browse
    @Environment(Model.self) private var model
    @Environment(\.style) private var style
    @State private var refused = false

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                chip("A to Z", on: !browse.nearest) { browse.nearest = false }
                chip("Nearest to me", on: browse.nearest) {
                    Task {
                        do { _ = try await model.locator.now(); browse.nearest = true } catch { refused = true }
                    }
                }
                Menu {
                    Button("All areas") { browse.area = nil }
                    ForEach(Set(model.cameras.map(\.area)).sorted(), id: \.self) { a in Button(a) { browse.area = a } }
                } label: {
                    look(browse.area ?? "Area", on: browse.area != nil, icon: "chevron.down")
                }
            }
        }
        .scrollIndicators(.hidden)
        .alert("Couldn't find where you are", isPresented: $refused) { Button("OK") {} } message: {
            Text("Check that Location is allowed for this app in Settings.")
        }
    }

    private func chip(_ text: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { look(text, on: on) }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func look(_ text: String, on: Bool, icon: String? = nil) -> some View {
        HStack(spacing: 6) {
            Text(text).padding(.top, style.nudge)
            if let icon { Image(systemName: icon).font(.caption) }
        }
        .font(style.font(15, .semi))
        .padding(.horizontal, 14).frame(minHeight: 44)
        .foregroundStyle(on ? style.onAccent : style.text)
        .background(on ? style.accent : style.panel, in: .rect(cornerRadius: style.radius))
    }
}

struct SavedTrips: View {
    @Environment(Model.self) private var model
    @Environment(\.style) private var style

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Trips").font(style.font(20, .bold))
            if model.trips.isEmpty {
                Text("Work out a route, tap Edit route, then Save this trip.").font(style.font(16)).foregroundStyle(style.dim)
            }
            ForEach(model.trips) { trip in
                HStack(spacing: 0) {
                    Button { model.open(trip) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(trip.name).font(style.font(18, .semi))
                            Text(trip.stops.map(\.name).joined(separator: " to ")).font(style.font(15)).foregroundStyle(style.dim).lineLimit(2)
                        }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10).padding(.leading, 14)
                        .contentShape(.rect)
                    }
                    Menu { Button("Delete trip", systemImage: "trash", role: .destructive) { model.remove(trip) } } label: {
                        Image(systemName: "ellipsis").frame(width: 48, height: 48).contentShape(.rect)
                    }
                    .accessibilityLabel("More for \(trip.name)")
                }
                .buttonStyle(.plain).foregroundStyle(style.text)
                .background(style.panel, in: .rect(cornerRadius: style.radius))
            }
        }
    }
}

struct NoFavourites: View {
    @Environment(\.style) private var style
    var body: some View {
        Text("Open a camera and tap the heart to keep it here.").font(style.font(16)).foregroundStyle(style.dim)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The bar at the bottom of the Road sign and Map looks.
struct Bar: View {
    @Environment(Model.self) private var model
    @Environment(\.style) private var style
    @Environment(\.show) private var show

    var body: some View {
        HStack(spacing: 6) {
            item("Route", .route)
            item("All cameras", .all)
            item("Saved", .saved)
            IconButton(icon: "paintpalette", label: "Change look") { show(.looks) }
        }
        .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 2)
        .background(style.panel.ignoresSafeArea())
    }

    private func item(_ text: String, _ page: Page) -> some View {
        let on = model.tab == page
        return Button { model.tab = page } label: {
            Text(text).font(style.font(16, .semi)).lineLimit(1).minimumScaleFactor(0.8).padding(.top, style.nudge)
                .frame(maxWidth: .infinity, minHeight: 46)
                .foregroundStyle(on ? style.onAccent : style.text)
                .background(on ? style.accent : .clear, in: .rect(cornerRadius: style.radius))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
