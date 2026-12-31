import AppKit
import ScreenCaptureKit
import VideoToolbox

/// Only retain percentages, a reset label and the last successful read time.
struct TeamReading: Codable {
    let quota: TeamQuota
    let time: Date
    let fromImage: Bool

    var shortTime: String {
        time.formatted(.dateTime.hour().minute())
    }

    static func imported(from url: URL) -> TeamReading? {
        guard url.isFileURL,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 3000
              ] as CFDictionary),
              let text = UsageOCR.recognize(image),
              let quota = TeamQuota.parse(text) else { return nil }
        let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        return TeamReading(quota: quota, time: modified ?? Date(), fromImage: true)
    }
}

/// The picker grants access to a single window for this session. Never enumerate
/// displays or request broad screen access, and never restore a filter from disk.
@MainActor
final class GrokWindow: NSObject, ObservableObject {
    private static let key = "GrokTeamReading"
    private static let bundle = "com.todesktop.230313mzl4w4u92"
    private let queue = DispatchQueue(label: "local.deskpulse.grok-ocr", qos: .utility)
    private var stream: SCStream?
    private var observing = false
    private var generation = 0
    @Published private(set) var reading: TeamReading?
    @Published private(set) var active = false
    @Published private(set) var current = false
    @Published private(set) var status = "选择窗口"

    override init() {
        super.init()
        if let data = UserDefaults.standard.data(forKey: Self.key) {
            reading = try? JSONDecoder().decode(TeamReading.self, from: data)
        }
    }

    func importImage(_ url: URL) {
        let version = generation
        queue.async {
            let value = TeamReading.imported(from: url)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == version, !self.current else { return }
                if let value {
                    if value.time > (self.reading?.time ?? .distantPast) { self.remember(value) }
                } else {
                    self.status = "未识别用量"
                }
            }
        }
    }

    private func remember(_ value: TeamReading) {
        reading = value
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: Self.key)
    }

    func choose() {
        let picker = SCContentSharingPicker.shared
        if !observing {
            picker.add(self)
            observing = true
        }
        var config = SCContentSharingPickerConfiguration()
        config.allowedPickerModes = [.singleWindow]
        config.allowsChangingSelectedContent = false
        // Narrow the picker to Grok Build where possible. Always verify the returned filter too.
        config.excludedBundleIDs = NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
            .filter { $0 != Self.bundle }
        picker.defaultConfiguration = config
        picker.isActive = true
        status = "请选 Grok Build"
        picker.present(using: .window)
    }

    func stop(clear: Bool = false) {
        generation += 1
        if let old = stream { old.stopCapture(completionHandler: nil) }
        stream = nil
        active = false
        current = false
        if observing {
            SCContentSharingPicker.shared.remove(self)
            SCContentSharingPicker.shared.isActive = false
            observing = false
        }
        status = "选择窗口"
        if clear {
            reading = nil
            UserDefaults.standard.removeObject(forKey: Self.key)
        }
    }

    private func begin(_ filter: SCContentFilter) {
        guard observing, filter.style == .window, filter.includedWindows.count == 1,
              let owner = filter.includedWindows.first?.owningApplication,
              owner.bundleIdentifier == Self.bundle,
              let app = NSRunningApplication(processIdentifier: owner.processID),
              app.bundleURL?.lastPathComponent == "Grok Build.app" else {
            cancel("请选择 Grok Build")
            return
        }
        if let previous = stream { previous.stopCapture(completionHandler: nil) }
        generation += 1
        current = false
        active = true
        status = "正在识别…"
        let config = SCStreamConfiguration()
        let rect = filter.contentRect
        let scale = min(CGFloat(filter.pointPixelScale), 3000 / max(1, rect.width))
        if scale > 0 && rect.width > 0 && rect.height > 0 {
            config.width = Int((rect.width * scale).rounded())
            config.height = Int((rect.height * scale).rounded())
        }
        config.capturesAudio = false
        config.captureMicrophone = false
        config.includeChildWindows = false
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.minimumFrameInterval = CMTime(seconds: 2, preferredTimescale: 600)
        config.queueDepth = 3
        let new = SCStream(filter: filter, configuration: config, delegate: self)
        stream = new
        do {
            try new.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            let version = generation
            new.startCapture { [weak self] error in
                if error != nil {
                    Task { @MainActor in
                        guard let self, self.generation == version else { return }
                        self.stop()
                        self.status = "请重新选择"
                    }
                }
            }
        } catch {
            stop()
            status = "请重新选择"
        }
    }

    private func cancel(_ reason: String) {
        if stream == nil {
            stop()
            status = reason
        } else {
            status = current ? "窗口已连接" : "请打开用量页"
        }
    }

    private func receive(_ quota: TeamQuota?, from sender: SCStream) {
        guard stream === sender else { return }
        current = quota != nil
        status = current ? "窗口已连接" : "请打开用量页"
        if let quota, reading?.quota != quota || reading?.fromImage != false ||
            Date().timeIntervalSince(reading?.time ?? .distantPast) > 60 {
            remember(TeamReading(quota: quota, time: Date(), fromImage: false))
        }
    }
}

extension GrokWindow: SCContentSharingPickerObserver, SCStreamDelegate, SCStreamOutput {
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker,
                                         didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor in self.begin(filter) }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in self.cancel("选择窗口") }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor in self.cancel("请重新选择") }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            guard self.stream === stream else { return }
            self.stop()
        }
    }

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
                            of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let metadata = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = metadata.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: raw), status != .idle else { return }
        guard status == .complete, let buffer = sampleBuffer.imageBuffer else {
            Task { @MainActor in self.receive(nil, from: stream) }
            return
        }
        let result = autoreleasepool { () -> TeamQuota? in
            var frame: CGImage?
            guard VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &frame) == noErr,
                  let frame, let text = UsageOCR.recognize(frame) else { return nil }
            return TeamQuota.parse(text)
        }
        Task { @MainActor in self.receive(result, from: stream) }
    }
}
