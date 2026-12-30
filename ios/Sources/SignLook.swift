import SwiftUI

/// A green direction sign over a road that you scroll down.
struct SignLook: View {
    @Environment(Model.self) private var model
    @Environment(\.style) private var style
    @State private var browse = Browse()

    var body: some View {
        VStack(spacing: 0) {
            Sign { header }
            switch model.tab {
            case .route: if model.hasCameras { Road() } else { ScrollView { RouteNote() } }
            case .all: list(browse.list(model))
            case .saved:
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        SavedTrips()
                        Text("Cameras").font(style.font(20, .bold))
                        if model.favourites.isEmpty { NoFavourites() }
                        ForEach(model.favouriteCameras) { SignCard(camera: $0) }
                    }
                    .padding(14)
                }
            }
            Bar()
        }
    }

    @ViewBuilder private var header: some View {
        switch model.tab {
        case .route: SignStops()
        case .all:
            VStack(alignment: .leading, spacing: 10) {
                Text("All cameras").font(style.font(24, .semi))
                SearchField(prompt: "Road or place", text: $browse.query)
            }
        case .saved: Text("Saved").font(style.font(24, .semi)).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func list(_ found: [Camera]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                BrowseChips(browse: $browse)
                Text("\(found.count) cameras").font(style.font(15)).foregroundStyle(style.dim)
                ForEach(found) { SignCard(camera: $0, area: true) }
            }
            .padding(14)
        }
        .scrollDismissesKeyboard(.immediately)
    }
}

private struct Sign<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.style) private var style
    var body: some View {
        content
            .foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 13)
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.white, lineWidth: 2.5) }
            .padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 12)
            .background(style.accent.ignoresSafeArea())
    }
}

private struct SignStops: View {
    @Environment(Model.self) private var model
    @Environment(\.style) private var style
    @Environment(\.show) private var show

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.stops.isEmpty {
                Text("Notts Cams").font(style.font(24, .semi))
            } else {
                // A long trip keeps its start and its last two stops on the sign.
                let n = model.stops.count
                let few = n <= 4 ? Array(model.stops.indices) : [0, n - 2, n - 1]
                ForEach(few, id: \.self) { i in
                    if n > 4 && i == n - 2 { Text("\(n - 3) more stops").font(style.font(15)) }
                    row(i)
                }
                HStack(spacing: 8) {
                    Button { show(.search(replacing: nil)) } label: { label("Add a stop").foregroundStyle(style.accent).background(.white, in: .rect(cornerRadius: 8)) }
                    Button { show(.edit) } label: { label("Edit route").overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.white, lineWidth: 2) } }
                }
                .buttonStyle(.plain).padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func label(_ text: String) -> some View {
        Text(text).font(style.font(16, .semi)).padding(.top, 3).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
    }

    private func row(_ i: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(model.stops[i].name).font(style.font(23, .semi)).lineLimit(1).minimumScaleFactor(0.75)
            Spacer(minLength: 0)
            if i == 0 {
                Text("Start").font(style.font(14))
            } else if model.legs.indices.contains(i - 1) {
                Text(model.legs[i - 1].roads.prefix(2).joined(separator: " ")).font(style.font(19, .semi)).foregroundStyle(Color.hex(0xFFD400)).layoutPriority(1)
            }
        }
    }
}

private struct Road: View {
    @Environment(Model.self) private var model
    @Environment(\.style) private var style

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.summary).font(style.font(16, .semi))
                    if let alerts = model.alerts { Text(alerts).font(style.font(16, .semi)).foregroundStyle(style.alarm) }
                }
                ForEach(model.legs) { leg in
                    ForEach(leg.items) { item in
                        switch item {
                        case .camera(let c): SignCard(camera: c)
                        case .incident(let i): IncidentRow(incident: i).padding(12).background(.white, in: .rect(cornerRadius: 8))
                        }
                    }
                    Text(model.legs.count > 1 ? "Stop \(leg.id + 1): \(leg.to.name)" : leg.to.name)
                        .font(style.font(18, .bold)).padding(.top, 3)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.white, in: .rect(cornerRadius: 8))
                        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(style.text, lineWidth: 3) }
                }
            }
            .padding(.leading, 58).padding(.trailing, 14).padding(.vertical, 16)
            .background(alignment: .leading) { lane }
        }
        .refreshable { model.replan() }
    }

    private var lane: some View {
        ZStack {
            Color.hex(0x2C3330)
            Path { p in p.move(to: .init(x: 14, y: 0)); p.addLine(to: .init(x: 14, y: 100_000)) }
                .stroke(.white, style: StrokeStyle(lineWidth: 3, dash: [16, 14]))
        }
        .frame(width: 28).clipped().padding(.leading, 16)
        .accessibilityHidden(true)
    }
}

struct SignCard: View {
    let camera: Camera
    var area = false
    @Environment(\.style) private var style
    @Environment(\.show) private var show

    var body: some View {
        Button { show(.camera(camera)) } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(camera.title).font(style.font(18, .semi)).lineLimit(2)
                    Spacer(minLength: 0)
                    Taken(camera: camera).font(style.font(14)).foregroundStyle(style.dim)
                }
                if area { Text([camera.roads, camera.area].compactMap(\.self).joined(separator: ", ")).font(style.font(15)).foregroundStyle(style.dim).lineLimit(2) }
                Picture(camera: camera).aspectRatio(1.96, contentMode: .fit).clipShape(.rect(cornerRadius: 8))
            }
            .multilineTextAlignment(.leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
