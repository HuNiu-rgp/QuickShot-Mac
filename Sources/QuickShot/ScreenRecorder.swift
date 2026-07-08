import AVFoundation
import CoreMedia
import ScreenCaptureKit

final class ScreenRecorder: NSObject {
    enum State {
        case idle
        case recording
        case paused
    }

    private let saveDirectory: URL
    private var rect = CGRect.zero
    private var finalURL: URL?
    private var segmentURLs: [URL] = []
    private var stream: SCStream?
    private var recordingOutput: SCRecordingOutput?
    private var pendingStopCompletion: ((Error?) -> Void)?
    private var state: State = .idle

    var onStateChanged: ((State) -> Void)?
    var onFailed: ((String) -> Void)?
    var onFinished: ((URL) -> Void)?

    init(saveDirectory: URL) {
        self.saveDirectory = saveDirectory
        super.init()
    }

    var isRecording: Bool {
        state != .idle
    }

    var isPaused: Bool {
        state == .paused
    }

    func start(rect: CGRect, outputURL: URL) {
        guard state == .idle else { return }
        self.rect = rect
        self.finalURL = outputURL
        self.segmentURLs.removeAll()
        startSegment()
    }

    func pause() {
        guard state == .recording else { return }
        finishCurrentSegment { [weak self] error in
            guard let self else { return }
            if let error {
                self.fail(error.localizedDescription)
                return
            }
            self.state = .paused
            self.onStateChanged?(.paused)
        }
    }

    func resume() {
        guard state == .paused else { return }
        startSegment()
    }

    func stop() {
        switch state {
        case .idle:
            return
        case .recording:
            finishCurrentSegment { [weak self] error in
                self?.finishAll(error: error)
            }
        case .paused:
            finishAll(error: nil)
        }
    }

    private func startSegment() {
        guard let finalURL else { return }
        guard #available(macOS 15.0, *) else {
            fail("当前系统不支持内置录屏输出，需要 macOS 15 或更高版本")
            return
        }

        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { [weak self] content, error in
            guard let self else { return }
            if let error {
                DispatchQueue.main.async { self.fail(error.localizedDescription) }
                return
            }
            guard let content, let display = self.display(for: self.rect, in: content) else {
                DispatchQueue.main.async { self.fail("没有找到可录制的显示器") }
                return
            }

            let segmentURL = self.segmentURL(for: finalURL, index: self.segmentURLs.count + 1)
            let filter = self.contentFilter(display: display, content: content)
            let configuration = self.streamConfiguration(for: self.rect)
            let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
            let outputConfiguration = SCRecordingOutputConfiguration()
            outputConfiguration.outputURL = segmentURL
            outputConfiguration.videoCodecType = .h264
            outputConfiguration.outputFileType = .mp4
            let recordingOutput = SCRecordingOutput(configuration: outputConfiguration, delegate: self)

            do {
                try stream.addRecordingOutput(recordingOutput)
            } catch {
                DispatchQueue.main.async { self.fail(error.localizedDescription) }
                return
            }

            stream.startCapture { error in
                DispatchQueue.main.async {
                    if let error {
                        self.fail(error.localizedDescription)
                        return
                    }
                    self.stream = stream
                    self.recordingOutput = recordingOutput
                    self.segmentURLs.append(segmentURL)
                    self.state = .recording
                    self.onStateChanged?(.recording)
                }
            }
        }
    }

    private func finishCurrentSegment(_ completion: @escaping (Error?) -> Void) {
        guard let stream else {
            completion(nil)
            return
        }
        pendingStopCompletion = completion
        stream.stopCapture { [weak self] error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.stream = nil
                self.recordingOutput = nil
                if let completion = self.pendingStopCompletion {
                    self.pendingStopCompletion = nil
                    completion(error)
                }
            }
        }
    }

    private func finishAll(error: Error?) {
        if let error {
            fail(error.localizedDescription)
            return
        }
        state = .idle
        onStateChanged?(.idle)

        guard let finalURL else {
            fail("录屏输出路径丢失")
            return
        }

        let validSegments = segmentURLs.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !validSegments.isEmpty else {
            fail("没有生成录屏片段")
            return
        }

        if validSegments.count == 1 {
            try? FileManager.default.removeItem(at: finalURL)
            do {
                try FileManager.default.moveItem(at: validSegments[0], to: finalURL)
                cleanTemporarySegments(keeping: finalURL)
                onFinished?(finalURL)
            } catch {
                fail(error.localizedDescription)
            }
            return
        }

        merge(segments: validSegments, into: finalURL)
    }

    private func merge(segments: [URL], into outputURL: URL) {
        let composition = AVMutableComposition()
        guard let videoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            fail("无法创建视频合成轨道")
            return
        }

        var cursor = CMTime.zero
        for url in segments {
            let asset = AVURLAsset(url: url)
            guard let sourceTrack = asset.tracks(withMediaType: .video).first else { continue }
            do {
                try videoTrack.insertTimeRange(CMTimeRange(start: .zero, duration: asset.duration), of: sourceTrack, at: cursor)
                cursor = cursor + asset.duration
            } catch {
                fail(error.localizedDescription)
                return
            }
        }

        try? FileManager.default.removeItem(at: outputURL)
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            fail("无法创建视频导出任务")
            return
        }
        exporter.outputURL = outputURL
        exporter.outputFileType = .mp4
        exporter.exportAsynchronously { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                if exporter.status == .completed {
                    self.cleanTemporarySegments(keeping: outputURL)
                    self.onFinished?(outputURL)
                } else {
                    self.fail(exporter.error?.localizedDescription ?? "视频合并失败")
                }
            }
        }
    }

    private func display(for rect: CGRect, in content: SCShareableContent) -> SCDisplay? {
        content.displays
            .max { first, second in
                first.frame.intersection(rect).area < second.frame.intersection(rect).area
            }
    }

    private func contentFilter(display: SCDisplay, content: SCShareableContent) -> SCContentFilter {
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let currentApp = content.applications.first { $0.processID == currentPID }
        if let currentApp {
            return SCContentFilter(display: display, excludingApplications: [currentApp], exceptingWindows: [])
        }
        return SCContentFilter(display: display, excludingWindows: [])
    }

    private func streamConfiguration(for rect: CGRect) -> SCStreamConfiguration {
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = rect
        configuration.width = max(2, Int(rect.width * scale))
        configuration.height = max(2, Int(rect.height * scale))
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        configuration.queueDepth = 3
        configuration.showsCursor = true
        configuration.capturesAudio = false
        return configuration
    }

    private func segmentURL(for finalURL: URL, index: Int) -> URL {
        finalURL
            .deletingLastPathComponent()
            .appendingPathComponent(".\(finalURL.deletingPathExtension().lastPathComponent)-part-\(index).mp4")
    }

    private func cleanTemporarySegments(keeping outputURL: URL) {
        for url in segmentURLs where url != outputURL {
            try? FileManager.default.removeItem(at: url)
        }
        segmentURLs.removeAll()
        finalURL = nil
    }

    private func fail(_ message: String) {
        cleanTemporarySegments(keeping: finalURL ?? URL(fileURLWithPath: "/dev/null"))
        state = .idle
        stream = nil
        recordingOutput = nil
        finalURL = nil
        onStateChanged?(.idle)
        onFailed?(message)
    }
}

@available(macOS 15.0, *)
extension ScreenRecorder: SCRecordingOutputDelegate {
    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            self?.fail(error.localizedDescription)
        }
    }
}

extension ScreenRecorder: SCStreamDelegate {
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            self?.fail(error.localizedDescription)
        }
    }
}

private extension CGRect {
    var area: CGFloat {
        guard !isNull, !isEmpty else { return 0 }
        return width * height
    }
}
