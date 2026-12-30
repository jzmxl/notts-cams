import SwiftUI

/// The latest picture from one camera.
@MainActor @Observable
final class Feed {
    enum State { case waiting, ok, off, failed }

    let id: String
    private(set) var state = State.waiting
    private(set) var whole: UIImage?
    /// Without the council's black caption bars.
    private(set) var view: UIImage?
    private(set) var taken: Date?
    @ObservationIgnored private(set) var fetched = Date.distantPast
    @ObservationIgnored private var job: Task<Void, Never>?

    init(id: String) { self.id = id }

    /// Cameras send a new picture roughly every 75 seconds.
    static let every = 45.0

    func load(force: Bool = false) async {
        if let job { return await job.value }
        if !force && Date.now.timeIntervalSince(fetched) < Self.every - 1 { return }
        // Its own task, so that scrolling one view away does not stop another view of the same camera.
        let new = Task { await fetch() }
        job = new
        await new.value
        job = nil
    }

    private func fetch() async {
        guard let (data, answer) = try? await Pictures.session.data(from: Council.picture(id)),
              let http = answer as? HTTPURLResponse, http.statusCode == 200,
              let shot = await Task.detached(operation: { Shot(data) }).value else {
            // Keep showing an older picture, which carries its own time.
            if view == nil { state = .failed }
            fetched = .now.addingTimeInterval(10 - Self.every)
            return
        }
        fetched = .now
        taken = http.value(forHTTPHeaderField: "Last-Modified").flatMap(Self.stamp.date)
        whole = shot.whole
        view = shot.view
        state = shot.blank ? .off : .ok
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
    var isOld: Bool { taken.map { Date.now.timeIntervalSince($0) > 600 } ?? false }
}

private struct Shot: @unchecked Sendable {
    let whole: UIImage
    let view: UIImage
    let blank: Bool

    init?(_ data: Data) {
        guard let image = UIImage(data: data)?.preparingForDisplay(), let cg = image.cgImage else { return nil }
        whole = image
        let bar = 21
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
        blank = Blank.isBlank(grey: grey)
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

    func feed(_ id: String) -> Feed {
        if let f = feeds[id] { return f }
        let f = Feed(id: id)
        feeds[id] = f
        return f
    }

    func appeared(_ id: String) {
        showing[id, default: 0] += 1
        order.removeAll { $0 == id }
        order.append(id)
        // A full picture takes about 1.4 MB, so drop the ones seen longest ago.
        while order.count > 80, let i = order.firstIndex(where: { showing[$0, default: 0] == 0 }) {
            feeds[order.remove(at: i)]?.forget()
        }
    }

    func vanished(_ id: String) { showing[id, default: 1] -= 1 }
}

/// Shows a camera and keeps it up to date for as long as it is on screen.
struct Picture: View {
    let camera: Camera
    var whole = false
    var small = false
    @Environment(\.style) private var style
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let feed = Pictures.shared.feed(camera.id)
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
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(camera.name), \(feed.state == .ok ? "picture from \(feed.when)" : "no picture")")
        .accessibilityAddTraits(.isImage)
        .onAppear { Pictures.shared.appeared(camera.id) }
        .onDisappear { Pictures.shared.vanished(camera.id) }
        .task(id: phase == .active) {
            guard phase != .background else { return }
            while !Task.isCancelled {
                await feed.load()
                try? await Task.sleep(for: .seconds(feed.state == .failed ? 10 : Feed.every))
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
        let feed = Pictures.shared.feed(camera.id)
        if feed.state == .ok, !feed.when.isEmpty {
            if feed.isOld {
                Label("\(prefix)\(feed.when)", systemImage: "clock.badge.exclamationmark").foregroundStyle(style.warn)
            } else {
                Text("\(prefix)\(feed.when)")
            }
        }
    }
}
