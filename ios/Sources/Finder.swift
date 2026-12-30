import CoreML
import UIKit

/// Counts the vehicles in a picture, on the phone.
actor VehicleCounter {
    static let shared = VehicleCounter()
    private static let wide = 640, high = 384

    private var model: MLModel?
    private var failed = false
    private let learned: [String: Learned] = {
        guard let u = Bundle.main.url(forResource: "learned", withExtension: "json"), let d = try? Data(contentsOf: u) else { return [:] }
        return (try? JSONDecoder().decode([String: Learned].self, from: d)) ?? [:]
    }()

    private func load() throws -> MLModel {
        if let model { return model }
        let setup = MLModelConfiguration()
        // The graphics chip isn't available to an app in the background.
        setup.computeUnits = .cpuAndNeuralEngine
        guard let u = Bundle.main.url(forResource: "VehicleFinder", withExtension: "mlmodelc") else { throw CocoaError(.fileNoSuchFile) }
        let m = try MLModel(contentsOf: u, configuration: setup)
        model = m
        return m
    }

    func rate(_ picture: CGImage, camera: Camera, taken: Date) -> Rated? {
        guard !failed else { return nil }
        do {
            let seen = learned[camera.id] ?? Learned(parked: [], usual: 0)
            let n = Learned.count(try find(in: picture), parked: seen.parked)
            return Learned.rate(n, usual: seen.usual, motorway: camera.source == .highways, dark: Sun.down(taken)).map { Rated(count: n, busy: $0, at: .now) }
        } catch {
            failed = true
            return nil
        }
    }

    private func find(in picture: CGImage) throws -> [(box: Box, sure: Double)] {
        let w = Self.wide, h = Self.high
        var made: CVPixelBuffer?
        let options = [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, options, &made)
        guard let buffer = made else { throw CocoaError(.featureUnsupported) }
        // The model was trained on pictures fitted into the top left corner, on mid grey.
        let scale = min(Double(w) / Double(picture.width), Double(h) / Double(picture.height))
        let fitted = CGSize(width: Double(picture.width) * scale, height: Double(picture.height) * scale)
        CVPixelBufferLockBaseAddress(buffer, [])
        let info = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: w, height: h, bitsPerComponent: 8,
                                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info)
        context?.setFillColor(red: 114 / 255, green: 114 / 255, blue: 114 / 255, alpha: 1)
        context?.fill(CGRect(x: 0, y: 0, width: w, height: h))
        context?.interpolationQuality = .medium
        context?.draw(picture, in: CGRect(x: 0, y: Double(h) - fitted.height, width: fitted.width, height: fitted.height))
        CVPixelBufferUnlockBaseAddress(buffer, [])

        let input = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: buffer)])
        guard let out = try load().prediction(from: input).featureValue(for: "found")?.multiArrayValue else { throw CocoaError(.featureUnsupported) }
        // Each row is the middle x, middle y, width, height and how sure it is.
        let values = MLShapedArray<Float>(converting: out)
        var found: [(box: Box, sure: Double)] = [], broken = false
        values.withUnsafeShapedBufferPointer { p, shape, strides in
            for i in 0..<shape[0] {
                let at = i * strides[0], step = strides[1]
                let sure = Double(p[at + 4 * step])
                if !(sure <= 1.01) { broken = true }
                guard sure > 0.3 else { continue }
                let bw = Double(p[at + 2 * step]) / fitted.width, bh = Double(p[at + 3 * step]) / fitted.height
                found.append((Box(x: Double(p[at]) / fitted.width - bw / 2, y: Double(p[at + step]) / fitted.height - bh / 2, w: bw, h: bh), sure))
            }
        }
        // No rating is better than a wrong one.
        guard !broken else { throw CocoaError(.featureUnsupported) }
        return found
    }
}

/// One picture from the last half hour.
struct Moment: Identifiable, Hashable {
    let at: Date
    let count: Int?
    let file: URL
    var id: Date { at }
    var image: UIImage? { UIImage(contentsOfFile: file.path()) }
}

/// Keeps the pictures the app has loaded for half an hour, so that they can be played back.
actor History {
    static let shared = History()
    static let span = 1_800.0
    private let folder = URL.cachesDirectory.appending(path: "history")
    private var tidied = Date.distantPast

    func add(_ data: Data, camera: String, at: Date, count: Int?) {
        let own = folder.appending(path: camera)
        try? FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        let stamp = "\(Int(at.timeIntervalSince1970))_"
        let kept = (try? FileManager.default.contentsOfDirectory(atPath: own.path())) ?? []
        guard !kept.contains(where: { $0.hasPrefix(stamp) }) else { return }
        try? data.write(to: own.appending(path: "\(stamp)\(count.map(String.init) ?? "x").jpg"))
        if Date.now.timeIntervalSince(tidied) > 120 { tidy() }
    }

    func recent(_ camera: String) -> [Moment] {
        let own = folder.appending(path: camera)
        return ((try? FileManager.default.contentsOfDirectory(at: own, includingPropertiesForKeys: nil)) ?? []).compactMap { u in
            let parts = u.deletingPathExtension().lastPathComponent.split(separator: "_")
            guard parts.count == 2, let t = Double(parts[0]) else { return nil }
            let at = Date(timeIntervalSince1970: t)
            return Date.now.timeIntervalSince(at) < Self.span + 60 ? Moment(at: at, count: Int(parts[1]), file: u) : nil
        }
        .sorted { $0.at < $1.at }
    }

    private func tidy() {
        tidied = .now
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        for u in files where u.pathExtension == "jpg" {
            let t = Double(u.lastPathComponent.split(separator: "_").first ?? "") ?? 0
            if Date.now.timeIntervalSince1970 - t > Self.span + 300 { try? FileManager.default.removeItem(at: u) }
        }
    }
}
