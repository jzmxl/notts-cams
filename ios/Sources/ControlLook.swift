import SwiftUI

/// A dark wall of pictures with one large screen on top.
struct ControlLook: View {
    @Environment(Model.self) private var model
    @Environment(\.style) private var style
    @Environment(\.show) private var show
    @State private var browse = Browse()
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6, alignment: .top), count: 3)

    var body: some View {
        VStack(spacing: 8) {
            top
            tabs
            if let main { screen(main) }
            ScrollView {
                wall.padding(.top, 2).padding(.bottom, 20)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .padding(.horizontal, 10).padding(.top, 4)
    }

    private var shown: [Camera] {
        switch model.tab {
        case .route: model.routeCameras
        case .all: browse.list(model)
        case .saved: model.favouriteCameras
        }
    }
    private var main: Camera? { shown.first { $0.id == model.picked } ?? shown.first }

    @ViewBuilder private var top: some View {
        HStack(spacing: 8) {
            if model.tab == .all {
                SearchField(prompt: "Road or place", text: $browse.query)
            } else {
                Button { show(model.stops.isEmpty ? .search(replacing: nil) : .edit) } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        if model.stops.isEmpty {
                            Text("Address, postcode or road").font(style.font(17)).foregroundStyle(style.dim)
                        } else {
                            Text(model.tripName).font(style.font(16, .semi)).lineLimit(1)
                            if model.plan == .ready { Text(model.summary).font(style.font(14)).foregroundStyle(style.dim).lineLimit(1).minimumScaleFactor(0.8) }
                        }
                    }
                    .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                    .background(style.panel, in: .rect(cornerRadius: 6)).contentShape(.rect)
                }
                .buttonStyle(.plain)
                Button("Add") { show(.search(replacing: nil)) }.buttonStyle(Fill())
            }
            IconButton(icon: "gearshape", label: "Settings and looks") { show(.settings) }
        }
    }

    private var tabs: some View {
        HStack(spacing: 4) {
            tab(model.routeCameras.isEmpty ? "My route" : "My route (\(model.routeCameras.count))", .route)
            tab("All (\(model.cameras.count))", .all)
            tab("Saved", .saved)
        }
        .padding(4).background(style.blank, in: .rect(cornerRadius: 6))
    }

    private func tab(_ text: String, _ page: Page) -> some View {
        let on = model.tab == page
        return Button { model.tab = page } label: {
            Text(text).font(style.font(16, .semi)).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(on ? style.ground : style.text)
                .background(on ? style.text : .clear, in: .rect(cornerRadius: 4)).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func screen(_ c: Camera) -> some View {
        Button { show(.camera(c)) } label: {
            VStack(spacing: 0) {
                Picture(camera: c).aspectRatio(1.96, contentMode: .fit)
                HStack(spacing: 10) {
                    Text(c.title).font(style.font(18, .bold)).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    // Dark on amber here, even when the picture is old.
                    Taken(camera: c).font(style.font(15, .semi)).environment(\.style, dark)
                }
                .foregroundStyle(style.onAccent)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(style.accent)
            }
            .clipShape(.rect(cornerRadius: 4))
        }
        .buttonStyle(.plain)
    }

    private var dark: Style {
        Style(face: style.face, bold: style.bold, ground: style.ground, panel: style.panel, text: style.onAccent, dim: style.onAccent, accent: style.accent,
              onAccent: style.onAccent, blank: style.blank, warn: style.onAccent, radius: style.radius, scheme: style.scheme)
    }

    @ViewBuilder private var wall: some View {
        switch model.tab {
        case .route:
            if model.hasCameras {
                if let alerts = model.alerts {
                    Button { if !model.incidents.isEmpty { show(.incidents) } } label: {
                        HStack {
                            Text(alerts).font(style.font(16, .semi)).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            if !model.incidents.isEmpty { Image(systemName: "chevron.right").font(.footnote.weight(.bold)) }
                        }
                        .foregroundStyle(style.alarm).padding(.horizontal, 12).frame(minHeight: 44)
                        .background(style.panel, in: .rect(cornerRadius: 5)).contentShape(.rect)
                    }
                    .buttonStyle(.plain).padding(.bottom, 6)
                }
                LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                    ForEach(model.legs) { leg in
                        Section {
                            ForEach(leg.cameras, id: \.camera.id) { tile($0.camera, number: true) }
                        } footer: {
                            Label(leg.to.name, systemImage: "flag.fill").font(style.font(16, .semi)).foregroundStyle(style.accent)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
                        }
                    }
                }
            } else {
                RouteNote()
            }
        case .all:
            VStack(alignment: .leading, spacing: 8) {
                BrowseChips(browse: $browse)
                if shown.isEmpty { Text("No cameras match that").font(style.font(16)).foregroundStyle(style.dim) }
                LazyVGrid(columns: columns, spacing: 8) { ForEach(shown) { tile($0) } }
            }
        case .saved:
            VStack(alignment: .leading, spacing: 12) {
                if model.favourites.isEmpty { NoFavourites() }
                LazyVGrid(columns: columns, spacing: 8) { ForEach(shown) { tile($0) } }
                SavedTrips()
            }
        }
    }

    private func tile(_ c: Camera, number: Bool = false) -> some View {
        let n = number ? (model.routeCameras.firstIndex(of: c) ?? 0) + 1 : 0
        return Button { model.picked = c.id } label: {
            VStack(spacing: 0) {
                Picture(camera: c, small: true).aspectRatio(1.7, contentMode: .fit)
                Text(number ? "\(n). \(c.title)" : c.title).font(style.font(14)).lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 7).padding(.vertical, 4)
            }
            .background(style.blank).clipShape(.rect(cornerRadius: 4))
            .overlay { if c.id == main?.id { RoundedRectangle(cornerRadius: 4).strokeBorder(style.accent, lineWidth: 2) } }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(c.id == main?.id ? .isSelected : [])
    }
}
