import AVFoundation
import ScreenCaptureKit

final class RecordingStreamDelegate: NSObject, SCStreamDelegate {
    private let onFailure: RecordingFailureHandler

    init(onFailure: @escaping RecordingFailureHandler) {
        self.onFailure = onFailure
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor [onFailure] in onFailure(error) }
    }
}

@MainActor
final class RecordingSession {
    let destination: RecordingDestination
    private let delegate: RecordingStreamDelegate
    private let stream: SCStream
    private let engine: RecordingEngine
    private var started = false

    init(request: RecordingRequest, directory: URL, onFailure: @escaping RecordingFailureHandler) throws {
        let target = request.target
        let settings = request.settings
        let audioOnly = target.audioOnly
        let filter = target.makeFilter(excluding: request.excludedApplications)
        let (width, height) = target.dimensions(filter: filter, highResolution: settings.highResolution)
        let recordMic = !audioOnly && settings.recordMic
        let configuration: SCStreamConfiguration
        if #available(macOS 15, *), !audioOnly, settings.hdr, utsname.isAppleSilicon {
            configuration = SCStreamConfiguration(preset: .captureHDRStreamCanonicalDisplay)
        } else {
            configuration = SCStreamConfiguration()
        }
        if #available(macOS 15, *) {
            configuration.captureMicrophone = recordMic
        }
        configuration.width = width
        configuration.height = height
        configuration.queueDepth = 5
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: settings.frameRate)
        configuration.showsCursor = settings.showCursor
        configuration.capturesAudio = true
        configuration.sampleRate = RecordingSettings.sampleRate
        configuration.channelCount = RecordingSettings.channelCount

        destination = try RecordingDestination(
            directory: directory,
            name: settings.recordingName(at: Date()),
            fileExtension: audioOnly ? settings.audioFileExtension : settings.videoFormat.rawValue
        )
        delegate = RecordingStreamDelegate(onFailure: onFailure)
        stream = SCStream(filter: filter, configuration: configuration, delegate: delegate)

        let url = destination.stagingURL
        if audioOnly {
            engine = AudioFileEngine(url: url, settings: settings.audioOutputSettings(audioOnly: true), onFailure: onFailure)
        } else if #available(macOS 15, *), settings.useSystemRecorder {
            engine = SystemEngine(url: url, fileType: settings.videoFileType, codec: settings.videoCodec, onFailure: onFailure)
        } else {
            engine = ClassicAssetWriterEngine(
                url: url, fileType: settings.videoFileType, codec: settings.videoCodec,
                width: width, height: height, frameRate: settings.frameRate, quality: settings.videoQuality,
                audioSettings: settings.audioOutputSettings(audioOnly: false), recordMic: recordMic, onFailure: onFailure
            )
        }
    }

    func start(shouldCapture: () -> Bool) async throws -> Bool {
        try await engine.prepare(stream: stream)
        guard shouldCapture() else { return false }
        try await stream.startCapture()
        started = true
        return true
    }

    func finish() async throws {
        guard started else {
            try await engine.finish(.notStarted, stream: stream)
            return
        }

        let endTime = CMClockGetTime(stream.synchronizationClock ?? CMClockGetHostTimeClock())
        let end: CaptureEnd
        do {
            try await stream.stopCapture()
            end = .stopped(endTime)
        } catch {
            end = .stopFailed(endTime, error)
        }

        try await engine.finish(end, stream: stream)
        if case .stopFailed(_, let error) = end { throw error }
    }

    var recordedDuration: TimeInterval? {
        if #available(macOS 15, *), let system = engine as? SystemEngine {
            return system.recordedDuration
        }
        return nil
    }

    var recordedBytes: Int64? {
        if #available(macOS 15, *), let system = engine as? SystemEngine {
            return system.recordedFileSize
        }
        return (try? destination.stagingURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
    }
}
