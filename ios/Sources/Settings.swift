import SwiftUI

// MARK: Settings

struct SettingsSheet: View {
    @Environment(Model.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""

    var body: some View {
        @Bindable var model = model
        let style = model.look.style
        NavigationStack {
            Form {
                Section("Look") {
                    ForEach(Look.allCases) { LookRow(option: $0) }
                }
                .listRowBackground(style.panel)

                Section {
                    Toggle("Motorway cameras", isOn: $model.motorways).font(style.font(17, .semi))
                } footer: {
                    note("Adds National Highways cameras on the M1 and other motorways along your route. The pictures are Crown copyright and for your own private use. Don't view them while driving.", style)
                }
                .listRowBackground(style.panel)

                Section {
                    SecureField("TomTom key", text: $key, prompt: Text("Paste your TomTom key").foregroundStyle(style.dim))
                        .font(style.font(17)).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onSubmit(saveKey)
                    if !model.tomtomKey.isEmpty { Button("Remove the key", role: .destructive) { key = ""; model.tomtomKey = "" }.font(style.font(17)) }
                    Link("Get a free key", destination: URL(string: "https://developer.tomtom.com")!).font(style.font(17))
                } header: {
                    Text("Local roadworks and accidents")
                } footer: {
                    note("Motorways and trunk roads work without a key. The key adds local roads, and stays in this iPhone's Keychain.", style)
                }
                .listRowBackground(style.panel)

                Section {
                    NavigationLink("Morning check") { MorningView() }.font(style.font(17, .semi))
                }
                .listRowBackground(style.panel)

                Section {
                    Link("Nottingham Travelwise", destination: URL(string: "https://www.nottinghamtravelwise.org.uk")!)
                    Link("Traffic Cameras UK", destination: TrafficCamerasUK.page)
                    Link("Derbyshire County Council", destination: URL(string: "https://www.derbyshire.gov.uk")!)
                } header: {
                    Text("Where it comes from")
                } footer: {
                    note("Traffic Cameras UK lists the motorway cameras, roadworks and incidents, from National Highways. Local roadworks are by TomTom. Vehicles are counted on this iPhone, with YOLOX. After dark it can miss distant ones, so a road that may be quiet shows no rating.", style)
                }
                .font(style.font(17)).listRowBackground(style.panel)
            }
            .scrollContentBackground(.hidden).background(style.ground)
            .foregroundStyle(style.text)
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { saveKey(); dismiss() } } }
        }
        .onAppear { key = model.tomtomKey }
        .onDisappear(perform: saveKey)
    }

    private func saveKey() {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean != model.tomtomKey { model.tomtomKey = clean }
    }

    private func note(_ text: String, _ style: Style) -> some View { Text(text).font(style.font(14)).foregroundStyle(style.dim) }
}

private struct LookRow: View {
    let option: Look
    @Environment(Model.self) private var model

    var body: some View {
        let style = model.look.style, on = option == model.look
        Button { model.look = option } label: {
            HStack(spacing: 14) {
                Mini(look: option)
                VStack(alignment: .leading, spacing: 3) {
                    Text(option.name).font(option.style.font(18, .bold)).foregroundStyle(style.text)
                    Text(option.about).font(style.font(15)).foregroundStyle(style.dim)
                }
                Spacer(minLength: 0)
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title2).foregroundStyle(on ? style.accent : style.dim)
            }
            .multilineTextAlignment(.leading).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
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

// MARK: Roadworks and accidents

/// A red warning triangle.
struct Warning: View {
    let kind: Incident.Kind
    var body: some View {
        ZStack {
            Triangle().fill(.white)
            Triangle().stroke(Color.hex(0xC4161C), style: StrokeStyle(lineWidth: 4, lineJoin: .round))
            Image(systemName: icon).font(.system(size: 11, weight: .black)).foregroundStyle(.black).offset(y: 5)
        }
        .padding(2).accessibilityHidden(true)
    }
    private var icon: String {
        switch kind { case .accident: "car.fill"; case .closed: "xmark"; case .roadworks, .lane: "hammer.fill"; case .other: "exclamationmark" }
    }
}

private struct Triangle: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in p.move(to: .init(x: r.midX, y: r.minY)); p.addLine(to: .init(x: r.maxX, y: r.maxY)); p.addLine(to: .init(x: r.minX, y: r.maxY)); p.closeSubpath() }
    }
}

struct IncidentRow: View {
    let incident: Incident
    @Environment(\.style) private var style

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Warning(kind: incident.kind).frame(width: 38, height: 35)
            VStack(alignment: .leading, spacing: 3) {
                Text(incident.title).font(style.font(17, .semi))
                Text(incident.detail).font(style.font(15)).foregroundStyle(style.dim)
                if let last { Text(last).font(style.font(15, .semi)) }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var last: String? {
        let wait = incident.delay.flatMap { $0 >= 60 ? "\(Int($0 / 60)) min delay" : nil }
        let until = incident.ends.map { "Until \($0.formatted(.dateTime.day().month(.abbreviated).hour().minute()))" }
        let all = [wait, until].compactMap(\.self)
        return all.isEmpty ? nil : all.joined(separator: ". ")
    }
}

struct IncidentsSheet: View {
    @Environment(Model.self) private var model
    @Environment(\.style) private var style
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("On your route").font(style.font(22, .bold))
                    Spacer()
                    Button("Done") { dismiss() }.font(style.font(17, .semi)).foregroundStyle(style.text).frame(minHeight: 44)
                }
                ForEach(model.incidents) { i in
                    IncidentRow(incident: i).padding(14).background(style.panel, in: .rect(cornerRadius: style.radius))
                }
                if model.tomtomKey.isEmpty {
                    Text("This covers motorways and trunk roads. Add a TomTom key in Settings for local roads.").font(style.font(15)).foregroundStyle(style.dim)
                }
            }
            .padding(16)
        }
        .foregroundStyle(style.text).background(style.ground.ignoresSafeArea())
        .presentationDetents([.medium, .large])
    }
}

// MARK: Morning check

/// What Home Assistant needs to know to do the check. It is sent to a link that only the person has.
struct Morning: Codable, Equatable {
    var on = true
    var trip: UUID?
    var hour = 7
    var minute = 20
    /// 1 is Monday.
    var days: Set<Int> = [1, 2, 3, 4, 5]
    /// Tell me only if it is this many minutes slower than usual. 0 is every time.
    var slower = 5
    var camera: String?

    static let names = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
}

struct MorningView: View {
    @Environment(Model.self) private var model
    @Environment(\.style) private var style
    @State private var plan: Morning = Store.read("morning") ?? Morning()
    @State private var link = Secret.read("home assistant")
    @State private var status = Status.idle
    private enum Status: Equatable { case idle, sending, sent, failed(String) }

    private var trip: Trip? { model.trips.first { $0.id == plan.trip } }
    private var time: Binding<Date> {
        Binding { Calendar.current.date(bySettingHour: plan.hour, minute: plan.minute, second: 0, of: .now) ?? .now } set: {
            plan.hour = Calendar.current.component(.hour, from: $0)
            plan.minute = Calendar.current.component(.minute, from: $0)
        }
    }

    var body: some View {
        Form {
            Section {
                Toggle("Check in the morning", isOn: $plan.on)
                Picker("Trip", selection: $plan.trip) {
                    Text("Choose").tag(UUID?.none)
                    ForEach(model.trips) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                DatePicker("Check at", selection: time, displayedComponents: .hourAndMinute)
                Picker("Tell me", selection: $plan.slower) {
                    Text("Every time").tag(0)
                    ForEach([3, 5, 10, 15], id: \.self) { Text("If \($0) min slower").tag($0) }
                }
                Picker("Picture from", selection: $plan.camera) {
                    Text("No picture").tag(String?.none)
                    ForEach(choices) { Text($0.title).tag(String?.some($0.id)) }
                }
            } footer: {
                if model.trips.isEmpty { note("Save a trip first: tap Edit route, then Save this trip.") }
                else if trip?.stops.contains(where: \.isHere) == true { note("This trip starts from wherever you are. Choose one with a fixed start address.") }
            }
            .listRowBackground(style.panel)

            Section("Days") {
                HStack(spacing: 5) { ForEach(1...7, id: \.self) { day($0) } }
            }
            .listRowBackground(style.panel)

            Section {
                SecureField("Link", text: $link, prompt: Text("Paste the Home Assistant link").foregroundStyle(style.dim)).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(status == .sending ? "Sending" : "Save") { Task { await send(test: false) } }.disabled(!ready)
                Button("Send me one now") { Task { await send(test: true) } }.disabled(!ready)
            } header: {
                Text("Home Assistant")
            } footer: {
                switch status {
                case .sent: note("Sent to Home Assistant.")
                case .failed(let why): Text(why).font(style.font(14)).foregroundStyle(style.alarm)
                default: note("Home Assistant does the check, so it arrives even when this app is closed. The link stays in this iPhone's Keychain.")
                }
            }
            .listRowBackground(style.panel)
        }
        .font(style.font(17)).foregroundStyle(style.text)
        .scrollContentBackground(.hidden).background(style.ground)
        .navigationTitle("Morning check").navigationBarTitleDisplayMode(.inline)
    }

    private var ready: Bool {
        guard let trip, status != .sending else { return false }
        return !trip.stops.contains(where: \.isHere) && URL(string: link)?.scheme == "https"
    }

    private var choices: [Camera] {
        guard let trip else { return model.favouriteCameras }
        let along: [String] = Store.read("along \(trip.id.uuidString)") ?? []
        return along.isEmpty ? model.favouriteCameras : along.compactMap(model.camera)
    }

    private func day(_ n: Int) -> some View {
        let on = plan.days.contains(n)
        return Button { if on { plan.days.remove(n) } else { plan.days.insert(n) } } label: {
            Text(Morning.names[n - 1]).font(style.font(14, .semi)).frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(on ? style.onAccent : style.text).background(on ? style.accent : style.ground, in: .rect(cornerRadius: 7))
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func note(_ text: String) -> some View { Text(text).font(style.font(14)).foregroundStyle(style.dim) }

    private func send(test: Bool) async {
        guard let trip, let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
        status = .sending
        struct Message: Encodable { let test: Bool; let on: Bool; let name: String; let points: String; let time: String; let days: String; let slower: Int; let picture: String }
        let message = Message(
            test: test, on: plan.on, name: trip.stops.last?.name ?? trip.name,
            points: trip.stops.map { String(format: "%.5f,%.5f", $0.spot.lat, $0.spot.lon) }.joined(separator: ";"),
            time: String(format: "%02d:%02d:00", plan.hour, plan.minute),
            days: plan.days.sorted().map { Morning.names[$0 - 1].lowercased() }.joined(separator: ","), slower: plan.slower,
            picture: plan.camera.flatMap(model.camera)?.picture().absoluteString.components(separatedBy: "?").first ?? "")
        var ask = URLRequest(url: url, timeoutInterval: 20)
        ask.httpMethod = "POST"
        ask.setValue("application/json", forHTTPHeaderField: "Content-Type")
        ask.httpBody = try? JSONEncoder().encode(message)
        guard let (_, answer) = try? await URLSession.shared.data(for: ask), (answer as? HTTPURLResponse)?.statusCode == 200 else {
            status = .failed("Couldn't reach Home Assistant. Check the link and your connection.")
            return
        }
        Secret.save(link.trimmingCharacters(in: .whitespacesAndNewlines), "home assistant")
        Store.write(plan, "morning")
        status = .sent
    }
}
