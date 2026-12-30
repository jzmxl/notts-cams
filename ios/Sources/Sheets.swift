import MapKit
import SwiftUI

// MARK: Adding an address

@MainActor @Observable
final class Finder: NSObject, MKLocalSearchCompleterDelegate {
    private(set) var hits: [MKLocalSearchCompletion] = []
    private(set) var failed = false
    @ObservationIgnored private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
        completer.region = .init(center: .init(latitude: 53.05, longitude: -1.12), span: .init(latitudeDelta: 0.7, longitudeDelta: 0.7))
    }

    func look(for text: String) {
        failed = false
        if text.trimmingCharacters(in: .whitespaces).isEmpty { completer.cancel(); hits = [] } else { completer.queryFragment = text }
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        MainActor.assumeIsolated { hits = self.completer.results }
    }
    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        MainActor.assumeIsolated { failed = hits.isEmpty }
    }

    func stop(for hit: MKLocalSearchCompletion) async -> Stop? {
        guard let item = try? await MKLocalSearch(request: .init(completion: hit)).start().mapItems.first else { return nil }
        return Stop(name: hit.title, detail: hit.subtitle, spot: Spot(item.placemark.coordinate))
    }
}

struct SearchSheet: View {
    let replacing: Stop.ID?
    @Environment(Model.self) private var model
    @Environment(\.style) private var style
    @Environment(\.dismiss) private var dismiss
    @State private var finder = Finder()
    @State private var text = ""
    @State private var busy = false
    @State private var lost = false
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                SearchField(prompt: "Address, postcode or place", text: $text, fill: style.panel).focused($typing)
                Button("Cancel") { dismiss() }.font(style.font(16, .semi)).foregroundStyle(style.text).frame(minHeight: 46)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if text.isEmpty {
                        row("Current location", "Where you are when you open the route", "location.fill") { use(.here()) }
                        ForEach(model.recents) { r in row(r.name, r.detail, "clock") { var s = r; s.id = UUID(); use(s) } }
                    } else if finder.failed {
                        Text("Couldn't search. Check your connection.").font(style.font(16)).foregroundStyle(style.dim).padding(.vertical, 14)
                    }
                    ForEach(finder.hits, id: \.self) { hit in
                        row(hit.title, hit.subtitle, "mappin") { choose(hit) }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .padding(14)
        .background(style.ground.ignoresSafeArea()).foregroundStyle(style.text)
        .overlay { if busy { ProgressView().controlSize(.large) } }
        .disabled(busy)
        .onChange(of: text) { finder.look(for: text) }
        .onAppear {
            typing = true
            text = UserDefaults.standard.string(forKey: "testQuery") ?? ""
        }
        .onChange(of: finder.hits) { _, hits in
            if UserDefaults.standard.bool(forKey: "testPick"), !busy, let hit = hits.first { choose(hit) }
        }
        .alert("Couldn't find that place", isPresented: $lost) { Button("OK") {} } message: { Text("Try a postcode or a nearby road.") }
    }

    private func choose(_ hit: MKLocalSearchCompletion) {
        busy = true
        Task {
            let found = await finder.stop(for: hit)
            busy = false
            if let found { use(found) } else { lost = true }
        }
    }

    private func use(_ stop: Stop) {
        model.add(stop, replacing: replacing)
        model.tab = .route
        dismiss()
    }

    private func row(_ title: String, _ detail: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(style.accent).frame(width: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(style.font(17, .semi))
                    if !detail.isEmpty { Text(detail).font(style.font(14)).foregroundStyle(style.dim) }
                }
                Spacer(minLength: 0)
            }
            .multilineTextAlignment(.leading).padding(.vertical, 9).frame(minHeight: 54).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

// MARK: Editing the route

struct EditSheet: View {
    @Environment(Model.self) private var model
    @Environment(\.style) private var style
    @Environment(\.dismiss) private var dismiss
    @State private var replacing: Replacing?
    @State private var naming = false
    @State private var name = ""

    private struct Replacing: Identifiable { let id = UUID(); let stop: Stop.ID? }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(model.stops.enumerated()), id: \.element.id) { i, stop in
                        Button { replacing = Replacing(stop: stop.id) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: i == 0 ? "circle" : i == model.stops.count - 1 ? "flag.fill" : "\(min(i, 50)).circle.fill").foregroundStyle(style.accent)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(stop.name).font(style.font(17, .semi))
                                    if !stop.detail.isEmpty { Text(stop.detail).font(style.font(14)).foregroundStyle(style.dim) }
                                }
                            }
                            .foregroundStyle(style.text).frame(minHeight: 40)
                        }
                        .accessibilityHint("Changes this address")
                    }
                    .onMove(perform: model.move)
                    .onDelete(perform: model.remove)
                    Button("Add a stop", systemImage: "plus") { replacing = Replacing(stop: nil) }
                } footer: {
                    Text("Tap an address to change it. Drag the handles to change the order.").font(style.font(14)).foregroundStyle(style.dim)
                }
                .listRowBackground(style.panel)
                Section {
                    Button("Turn the route round", systemImage: "arrow.up.arrow.down") { model.turnRound() }.disabled(model.stops.count < 2)
                    Button("Save this trip", systemImage: "bookmark") { name = model.stops.last?.name ?? ""; naming = true }.disabled(model.stops.count < 2)
                    Button("Clear the route", systemImage: "trash", role: .destructive) { model.clear(); dismiss() }.disabled(model.stops.isEmpty)
                }
                .listRowBackground(style.panel)
            }
            .font(style.font(17))
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden).background(style.ground)
            .navigationTitle("Route").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .alert("Save this trip", isPresented: $naming) {
                TextField("Name", text: $name)
                Button("Save") { model.saveTrip(named: name) }
                Button("Cancel", role: .cancel) {}
            }
        }
        .sheet(item: $replacing) { SearchSheet(replacing: $0.stop).modifier(Dressed(style: style)) }
    }
}

// MARK: Choosing a look

struct LooksSheet: View {
    @Environment(Model.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let style = model.look.style
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Choose a look").font(style.font(22, .bold))
                    Spacer()
                    Button("Done") { dismiss() }.font(style.font(17, .semi)).foregroundStyle(style.text).frame(minHeight: 44)
                }
                ForEach(Look.allCases) { option in
                    let on = option == model.look
                    Button { model.look = option } label: {
                        HStack(spacing: 14) {
                            Mini(look: option)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(option.name).font(option.style.font(19, .bold))
                                Text(option.about).font(style.font(15)).foregroundStyle(style.dim)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title2).foregroundStyle(on ? style.accent : style.dim)
                        }
                        .multilineTextAlignment(.leading).padding(12)
                        .background(style.panel, in: .rect(cornerRadius: 14))
                        .overlay { if on { RoundedRectangle(cornerRadius: 14).strokeBorder(style.accent, lineWidth: 2.5) } }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(16)
        }
        .foregroundStyle(style.text).background(style.ground.ignoresSafeArea())
        .presentationDetents([.fraction(0.62), .large])
    }
}

/// A tiny drawing of each look.
private struct Mini: View {
    let look: Look
    var body: some View {
        let s = look.style
        ZStack(alignment: .top) {
            s.ground
            switch look {
            case .sign:
                VStack(spacing: 0) {
                    s.accent.frame(height: 32).overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(.white, lineWidth: 1.5).padding(5) }
                    HStack(spacing: 5) {
                        Color.hex(0x2C3330).frame(width: 7)
                        VStack(spacing: 5) { ForEach(0..<3, id: \.self) { _ in RoundedRectangle(cornerRadius: 2).fill(Color.hex(0x9FB0A8)) } }.padding(.vertical, 5)
                    }
                    .padding(.horizontal, 5)
                }
            case .map:
                VStack(spacing: 0) {
                    Path { p in
                        p.move(to: .init(x: 48, y: 9)); p.addLine(to: .init(x: 20, y: 24)); p.addLine(to: .init(x: 36, y: 38)); p.addLine(to: .init(x: 26, y: 52))
                    }
                    .stroke(s.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round)).frame(height: 56).background(Color.hex(0xDCE3E9))
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 3).fill(Color.hex(0x9DB0C2))
                        HStack(spacing: 3) { ForEach(0..<3, id: \.self) { _ in RoundedRectangle(cornerRadius: 1.5).fill(Color.hex(0x9DB0C2)) } }.frame(height: 9)
                    }
                    .padding(5).background(.white)
                }
            case .control:
                VStack(spacing: 4) {
                    VStack(spacing: 0) { Color.hex(0x5A6864); s.accent.frame(height: 6) }.frame(height: 36)
                    ForEach(0..<3, id: \.self) { _ in HStack(spacing: 4) { ForEach(0..<3, id: \.self) { _ in Color.hex(0x44504C) } } }
                }
                .padding(5)
            }
        }
        .frame(width: 66, height: 104).clipShape(.rect(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.gray.opacity(0.35)) }
        .accessibilityHidden(true)
    }
}

// MARK: One camera, full screen

struct Viewer: View {
    let first: Camera
    @Environment(Model.self) private var model
    @Environment(\.style) private var style
    @Environment(\.dismiss) private var dismiss
    @State private var now: Camera?
    @State private var zoom = 1.0
    @State private var pinched = 1.0
    @State private var shift = CGSize.zero
    @State private var dragged = CGSize.zero

    /// Steps along the route if the camera is on it.
    private var others: [Camera] {
        let route = model.routeCameras
        return route.contains(camera) ? route : [camera]
    }
    private var camera: Camera { now ?? first }

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                IconButton(icon: "xmark", label: "Close") { dismiss() }
                Spacer()
                IconButton(icon: "arrow.clockwise", label: "Refresh") { Task { await Pictures.shared.feed(camera.id).load(force: true) } }
                IconButton(icon: model.isFavourite(camera) ? "heart.fill" : "heart", label: model.isFavourite(camera) ? "Remove from saved" : "Save camera", strong: model.isFavourite(camera)) {
                    model.toggleFavourite(camera)
                }
            }
            .padding(.horizontal, 12)
            Spacer(minLength: 0)
            Picture(camera: camera, whole: true)
                .aspectRatio(16 / 9, contentMode: .fit)
                .scaleEffect(zoom * pinched).offset(x: shift.width + dragged.width, y: shift.height + dragged.height)
                .gesture(MagnifyGesture()
                    .onChanged { pinched = $0.magnification }
                    .onEnded { _ in withAnimation { zoom = min(6, max(1, zoom * pinched)); pinched = 1; if zoom == 1 { shift = .zero } } }
                    .simultaneously(with: DragGesture()
                        .onChanged { if zoom > 1 { dragged = $0.translation } }
                        .onEnded { _ in shift = CGSize(width: shift.width + dragged.width, height: shift.height + dragged.height); dragged = .zero }))
                .onTapGesture(count: 2) { withAnimation { zoom = zoom > 1 ? 1 : 2.5; shift = .zero } }
                .zIndex(-1)
            VStack(alignment: .leading, spacing: 4) {
                Text(camera.title).font(style.font(24, .bold))
                if let roads = camera.roads { Text(roads).font(style.font(17)) }
                HStack(spacing: 4) { Text("\(camera.area), camera \(camera.id)"); Taken(camera: camera, prefix: "at ") }.font(style.font(16)).foregroundStyle(style.dim)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16)
            Spacer(minLength: 0)
            if others.count > 1, let i = others.firstIndex(of: camera) {
                HStack(spacing: 10) {
                    IconButton(icon: "chevron.left", label: "Previous camera") { go(others[i - 1]) }.disabled(i == 0).opacity(i == 0 ? 0.35 : 1)
                    Text("Camera \(i + 1) of \(others.count) on your route").font(style.font(16)).frame(maxWidth: .infinity)
                    IconButton(icon: "chevron.right", label: "Next camera", strong: true) { go(others[i + 1]) }.disabled(i == others.count - 1).opacity(i == others.count - 1 ? 0.35 : 1)
                }
                .padding(.horizontal, 12)
            }
        }
        .padding(.vertical, 8)
        .foregroundStyle(style.text).background(style.ground.ignoresSafeArea())
    }

    private func go(_ c: Camera) {
        now = c
        model.picked = c.id
        zoom = 1; shift = .zero
    }
}
