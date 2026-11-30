import AVFoundation
import ScreenCaptureKit

@available(macOS 15, *)
@MainActor
final class SystemEngine: NSObject, RecordingEngine, SCRecordingOutputDelegate {
    private let configuration = SCRecordingOutputConfiguration()
    private let onFailure: RecordingFailureHandler
    private var output: SCRecordingOutput?
    private var completion: Result<Void, Error>?
    private var waiter: CheckedContinuation<Void, Error>?

    init(url: URL, fileType: AVFileType, codec: AVVideoCodecType, onFailure: @escaping RecordingFailureHandler) {
        self.onFailure = onFailure
        configuration.outputURL = url
        configuration.outputFileType = fileType
        configuration.videoCodecType = codec
    }

    func prepare(stream: SCStream) async throws {
        let output = SCRecordingOutput(configuration: configuration, delegate: self)
        try stream.addRecordingOutput(output)
        self.output = output
    }

    func finish(_ end: CaptureEnd, stream: SCStream) async throws {
        guard let output else { return }
        switch end {
        case .notStarted:
            try stream.removeRecordingOutput(output)
            return
        case .stopFailed:
            if completion == nil {
                try stream.removeRecordingOutput(output)
            }
        case .stopped:
            break
        }

        if let completion {
            try completion.get()
        } else {
            try await withCheckedThrowingContinuation { waiter = $0 }
        }
    }

    var recordedDuration: TimeInterval? {
        guard let duration = output?.recordedDuration.seconds, duration.isFinite else { return nil }
        return duration
    }

    var recordedFileSize: Int64? {
        output.map { Int64($0.recordedFileSize) }
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in complete(with: .success(())) }
    }

    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        Task { @MainActor in
            complete(with: .failure(error))
            onFailure(error)
        }
    }

    private func complete(with result: Result<Void, Error>) {
        guard completion == nil else { return }
        completion = result
        waiter?.resume(with: result)
        waiter = nil
    }
}
