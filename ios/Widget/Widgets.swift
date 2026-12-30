import AppIntents
import MapKit
import SwiftUI
import WidgetKit

@main
struct NottsCamsWidgets: WidgetBundle {
    var body: some Widget {
        CameraWidget()
        TripPictureWidget()
        TripTimeWidget()
    }
}

extension CameraEntry: TimelineEntry {}
extension TripEntry: TimelineEntry {}

// MARK: Choosing

struct CameraChoice: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Camera"
    static let defaultQuery = CameraChoices()
    let id: String
    let name: String
    let area: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", subtitle: "\(area)") }
    init(_ c: Camera) { id = c.id; name = c.title; area = c.area }
}

struct CameraChoices: EntityStringQuery {
    func entities(for ids: [String]) async throws -> [CameraChoice] { Store.cameras.filter { ids.contains($0.id) }.map(CameraChoice.init) }
    func entities(matching text: String) async throws -> [CameraChoice] { Store.cameras.filter { $0.matches(text) }.prefix(60).map(CameraChoice.init) }
    func suggestedEntities() async throws -> [CameraChoice] {
        let hearts: [String] = Store.read("favourites") ?? []
        let all = Store.cameras.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return (hearts.compactMap { id in all.first { $0.id == id } } + all.filter { !hearts.contains($0.id) }).map(CameraChoice.init)
    }
    func defaultResult() async -> CameraChoice? {
        let first = (Store.read("favourites") as [String]?)?.first ?? "2"
        return Store.cameras.first { $0.id == first }.map(CameraChoice.init)
    }
}

struct TripChoice: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Trip"
    static let defaultQuery = TripChoices()
    let id: String
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
    init(_ t: Trip) { id = t.id.uuidString; name = t.name }
}

struct TripChoices: EntityQuery {
    func entities(for ids: [String]) async throws -> [TripChoice] { Store.trips.filter { ids.contains($0.id.uuidString) }.map(TripChoice.init) }
    func suggestedEntities() async throws -> [TripChoice] { Store.trips.map(TripChoice.init) }
    func defaultResult() async -> TripChoice? { Store.trips.last.map(TripChoice.init) }
}

struct PickCamera: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Camera"
    @Parameter(title: "Camera") var camera: CameraChoice?
}

struct PickTrip: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Trip"
    static let description = IntentDescription("Pick a trip you saved in the app. If none are listed, type two addresses instead.")
    @Parameter(title: "Saved trip") var trip: TripChoice?
    @Parameter(title: "Or from") var from: String?
    @Parameter(title: "To") var to: String?
}

struct PickTripAndCamera: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Trip and picture"
    @Parameter(title: "Saved trip") var trip: TripChoice?
    @Parameter(title: "Picture from") var camera: CameraChoice?
    @Parameter(title: "Or from") var from: String?
    @Parameter(title: "To") var to: String?
}

struct CameraProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> CameraEntry { CameraEntry(date: .now) }
    func snapshot(for pick: PickCamera, in context: Context) async -> CameraEntry { await Load.camera(pick.camera?.id) }
    func timeline(for pick: PickCamera, in context: Context) async -> Timeline<CameraEntry> {
        Timeline(entries: [await Load.camera(pick.camera?.id)], policy: .after(.now.addingTimeInterval(15 * 60)))
    }
}

struct TripProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> TripEntry { TripEntry(date: .now) }
    func snapshot(for pick: PickTrip, in context: Context) async -> TripEntry { await Load.entry(pick.trip?.id, from: pick.from, to: pick.to) }
    func timeline(for pick: PickTrip, in context: Context) async -> Timeline<TripEntry> {
        Timeline(entries: [await Load.entry(pick.trip?.id, from: pick.from, to: pick.to)], policy: .after(.now.addingTimeInterval(15 * 60)))
    }
}

struct TripPictureProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> TripEntry { TripEntry(date: .now) }
    func snapshot(for pick: PickTripAndCamera, in context: Context) async -> TripEntry { await entry(pick) }
    func timeline(for pick: PickTripAndCamera, in context: Context) async -> Timeline<TripEntry> {
        Timeline(entries: [await entry(pick)], policy: .after(.now.addingTimeInterval(15 * 60)))
    }
    private func entry(_ pick: PickTripAndCamera) async -> TripEntry {
        var e = await Load.entry(pick.trip?.id, from: pick.from, to: pick.to)
        // With no camera picked, show the busiest one on the way.
        let best = e.along.filter { $0.busy != nil }.max { $0.busy! < $1.busy! }?.camera ?? e.along.dropFirst(e.along.count / 2).first?.camera
        e.picture = await Load.camera(pick.camera?.id ?? best?.id)
        return e
    }
}

// MARK: Widgets

struct CameraWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "Camera", intent: PickCamera.self, provider: CameraProvider()) { e in
            PictureCard(entry: e, title: e.camera?.title ?? "Camera", line: e.line, size: 14)
                .containerBackground(for: .widget) { PictureBack(entry: e) }
                .widgetURL(e.camera.flatMap { URL(string: "nottscams://camera/\($0.id)") })
        }
        .configurationDisplayName("Camera")
        .description("The latest picture from one camera.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct TripPictureWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "TripPicture", intent: PickTripAndCamera.self, provider: TripPictureProvider()) { e in
            PictureCard(entry: e.picture ?? CameraEntry(date: .now), title: e.title, line: e.line, size: 17)
                .containerBackground(for: .widget) { PictureBack(entry: e.picture ?? CameraEntry(date: .now)) }
                .widgetURL(e.link)
        }
        .configurationDisplayName("Trip with a picture")
        .description("How long a saved trip takes now, with a camera on the way.")
        .supportedFamilies([.systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct TripTimeWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "TripTime", intent: PickTrip.self, provider: TripProvider()) { e in
            Sized(entry: e).widgetURL(e.link).containerBackground(.white, for: .widget)
        }
        .configurationDisplayName("Trip time")
        .description("How long a saved trip takes in traffic now.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct Sized: View {
    let entry: TripEntry
    @Environment(\.widgetFamily) private var family
    var body: some View { TripTime(entry: entry, small: family == .systemSmall) }
}
