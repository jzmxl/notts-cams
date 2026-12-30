import SwiftUI

/// The latest picture from one camera.
@MainActor @Observable
final class Feed {
    enum State { case waiting, ok, off, failed }

    let camera: Camera
    var id: String { camera.id }
    private(set) var state = State.waiting
    private(set) var whole: UIImage?
    /// Without the council's black caption bars.
    private(set) var view: UIImage?
    private(set) var taken: Date?
    /// How many vehicles are moving or queueing, once the phone has counted them.
    private(set) var rated: Rated?
    @ObservationIgnored private(set) var fetched = Date.distantPast
    @ObservationIgnored private var job: Task<Void, Never>?

    init(_ camera: Camera) { self.camera = camera }

    /// Nottinghamshire sends a new picture roughly every 75 seconds, and Derbyshire every 10 minutes or so.
    var every: Double { camera.source == .derbyshire ? 240 : 45 }

    func load(force: Bool = false) async {
        if let job { return await job.value }
        if !force && Date.now.timeIntervalSince(fetched) < every - 1 { return }
        // Its own task, so that scrolling one view away does not stop another view of the same camera.
        let new = Task { await fetch() }
        job = new
        await new.value
        job = nil
    }

    private func fetch() async {
        guard let (data, answer) = try? await Pictures.session.data(from: camera.picture()),
              let http = answer as? HTTPURLResponse, http.statusCode == 200,
              let shot = await Task.detached(operation: { [camera] in Shot(data, camera: camera) }).value else {
            // Keep showing an older picture, which carries its own time.
            if view == nil { state = .failed }
            fetched = .now.addingTimeInterval(10 - every)
            return
        }
        fetched = .now
        let new = http.value(forHTTPHeaderField: "Last-Modified").flatMap(Self.stamp.date)
        let same = new != nil && new == taken && state == .ok
        taken = new ?? .now
        whole = shot.whole
        view = shot.view
        state = shot.blank ? .off : .ok
        if shot.blank { rated = nil; return }
        if same { return }
        rated = shot.view.cgImage == nil ? nil : await VehicleCounter.shared.rate(shot.view.cgImage!, camera: camera, taken: taken ?? .now)
        if let rated { Ratings.shared.note(rated, for: id) }
        await History.shared.add(data, camera: id, at: taken ?? .now, count: rated?.count)
    }

    func forget() { whole = nil; view = nil; state = .waiting; fetched = .distantPast }

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f
    }()

    /// Say the time, and add the day if the camera has been stuck since before today.
    var when: String {
        guard let taken else { return "" }
        return Calendar.current.isDateInToday(taken) ? taken.formatted(date: .omitted, time: .shortened)
            : taken.formatted(.dateTime.day().month(.abbreviated).hour().minute())
    }
    var isOld: Bool { taken.map { Date.now.timeIntervalSince($0) > (camera.source == .derbyshire ? 1_800 : 600) } ?? false }
    /// National Highways does not say when a picture was taken, other than on the picture.
    var stamp: String { when.isEmpty ? "" : camera.source == .highways ? "loaded \(when)" : when }
}

private struct Shot: @unchecked Sendable {
    let whole: UIImage
    let view: UIImage
    let blank: Bool

    init?(_ data: Data, camera: Camera) {
        guard let image = UIImage(data: data)?.preparingForDisplay(), let cg = image.cgImage else { return nil }
        whole = image
        let bar = camera.source == .nottinghamshire ? 21 : 0
        let inside = CGRect(x: 0, y: bar, width: cg.width, height: max(1, cg.height - bar * 2))
        view = cg.cropping(to: inside).map { UIImage(cgImage: $0) } ?? image

        let side = 24
        var grey = [UInt8](repeating: 0, count: side * side)
        let low = CGRect(x: 0, y: cg.height * 6 / 10, width: cg.width, height: cg.height * 3 / 10)
        grey.withUnsafeMutableBytes { raw in
            guard let part = cg.cropping(to: low),
                  let c = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            c.draw(part, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        // National Highways sends a smaller drawing instead of a picture when a camera is off.
        blank = Blank.isBlank(grey: grey) || (camera.source == .highways && cg.width < 400)
    }
}

@MainActor
final class Pictures {
    static let shared = Pictures()
    static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.httpMaximumConnectionsPerHost = 6
        c.timeoutIntervalForRequest = 20
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    private var feeds: [String: Feed] = [:]
    private var showing: [String: Int] = [:]
    private var order: [String] = []

    func feed(_ camera: Camera) -> Feed {
        if let f = feeds[camera.id] { return f }
        let f = Feed(camera)
        feeds[camera.id] = f
        return f
    }

    /// Loads a whole route a few at a time, so that every camera on it gets a rating.
    func load(_ cameras: [Camera]) async {
        await withTaskGroup(of: Void.self) { group in
            for (i, c) in cameras.enumerated() {
                if i >= 5 { await group.next() }
                if Task.isCancelled { return }
                group.addTask { await self.feed(c).load() }
            }
        }
    }

    func appeared(_ id: String) {
        showing[id, default: 0] += 1
        order.removeAll { $0 == id }
        order.append(id)
        // A full picture takes about 1.4 MB, so drop the ones seen longest ago.
        while order.count > 90, let i = order.firstIndex(where: { showing[$0, default: 0] == 0 }) {
            feeds[order.remove(at: i)]?.forget()
        }
    }

    func vanished(_ id: String) { showing[id, default: 1] -= 1 }
}

/// Shows a camera and keeps it up to date for as long as it is on screen.
struct Picture: View {
    enum Tag { case word, dot, none }
    let camera: Camera
    var whole = false
    var small = false
    var tag = Tag.word
    @Environment(\.style) private var style
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let feed = Pictures.shared.feed(camera)
        ZStack {
            style.blank
            switch feed.state {
            case .waiting:
                ProgressView().tint(style.dim)
            case .ok, .off where whole && feed.whole != nil:
                if let image = whole ? feed.whole : feed.view {
                    Color.clear.overlay { Image(uiImage: image).resizable().aspectRatio(contentMode: whole ? .fit : .fill) }.clipped()
                }
            case .off:
                note("No picture right now", "video.slash")
            case .failed:
                note("Couldn't load", "wifi.exclamationmark")
            }
        }
        .overlay(alignment: .bottomLeading) {
            if feed.state == .ok, let busy = feed.rated?.busy {
                switch tag {
                case .word: BusyTag(busy: busy, small: small).padding(small ? 5 : 9)
                case .dot: Circle().fill(busy.fill).stroke(.black.opacity(0.75), lineWidth: 1.5).frame(width: 13, height: 13).padding(6)
                case .none: EmptyView()
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(camera.name), \(feed.state == .ok ? "\(feed.rated?.busy.word ?? "picture"), \(feed.stamp)" : "no picture")")
        .accessibilityAddTraits(.isImage)
        .onAppear { Pictures.shared.appeared(camera.id) }
        .onDisappear { Pictures.shared.vanished(camera.id) }
        .task(id: phase == .active) {
            guard phase != .background else { return }
            while !Task.isCancelled {
                await feed.load()
                try? await Task.sleep(for: .seconds(feed.state == .failed ? 10 : feed.every))
            }
        }
        .id(camera.id)
    }

    private func note(_ text: String, _ icon: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(small ? .body : .title2)
            if !small { Text(text).font(style.font(15, .medium)) }
        }
        .foregroundStyle(style.dim)
    }
}

/// When the picture was taken, in amber once it is more than ten minutes old.
struct Taken: View {
    let camera: Camera
    var prefix = ""
    @Environment(\.style) private var style

    var body: some View {
        let feed = Pictures.shared.feed(camera)
        let prefix = camera.source == .highways ? "" : prefix
        if feed.state == .ok, !feed.when.isEmpty {
            if feed.isOld {
                Label("\(prefix)\(feed.stamp)", systemImage: "clock.badge.exclamationmark").foregroundStyle(style.warn)
            } else {
                Text("\(prefix)\(feed.stamp)")
            }
        }
    }
}

struct BusyTag: View {
    let busy: Busy
    var small = false
    @Environment(\.style) private var style
    var body: some View {
        Text(busy.word).font(style.font(small ? 12 : 15, .semi)).padding(.top, style.nudge * 0.6)
            .padding(.horizontal, small ? 6 : 9).padding(.vertical, small ? 3 : 5)
            .foregroundStyle(busy.ink).background(busy.fill, in: .rect(cornerRadius: small ? 5 : 7))
    }
}

/// Passes ratings on to the widgets, a batch at a time.
@MainActor
final class Ratings {
    static let shared = Ratings()
    private var all = Store.ratings.filter { $0.value.fresh() }
    private var job: Task<Void, Never>?

    func note(_ r: Rated, for id: String) {
        all[id] = r
        guard job == nil else { return }
        job = Task {
            try? await Task.sleep(for: .seconds(5))
            save()
            job = nil
        }
    }
    func save() { Store.write(all.filter { $0.value.fresh() }, "ratings") }
}
