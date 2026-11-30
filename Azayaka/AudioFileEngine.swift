import AVFAudio
import ScreenCaptureKit

final class AudioFileEngine: NSObject, RecordingEngine, SCStreamOutput, @unchecked Sendable {
    private let url: URL
    private let settings: [String: Any]
    private let onFailure: RecordingFailureHandler
    // The stream delivers samples here, and file creation and close use this queue too.
    private let queue = DispatchQueue(label: "dev.mnpn.Azayaka.audio", qos: .userInitiated)
    private var file: AVAudioFile?
    private var firstError: Error?

    init(url: URL, settings: [String: Any], onFailure: @escaping RecordingFailureHandler) {
        self.url = url
        self.settings = settings
        self.onFailure = onFailure
    }

    @MainActor func prepare(stream: SCStream) async throws {
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                continuation.resume(with: Result {
                    self.file = try AVAudioFile(forWriting: self.url, settings: self.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
                })
            }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sample.isValid, sample.numSamples > 0, let file, firstError == nil else { return }
        do {
            try sample.withAudioBufferList { buffers, _ in
                guard let description = sample.formatDescription,
                      let pcm = AVAudioPCMBuffer(pcmFormat: AVAudioFormat(cmAudioFormatDescription: description), bufferListNoCopy: buffers.unsafePointer) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                try file.write(from: pcm)
            }
        } catch {
            firstError = error
            Task { @MainActor [onFailure] in onFailure(error) }
        }
    }

    @MainActor func finish(_ end: CaptureEnd, stream: SCStream) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                let frameCount = self.file?.framePosition ?? 0
                // Releasing AVAudioFile closes it and updates the header on macOS 13–14.
                if #available(macOS 15, *) { self.file?.close() }
                self.file = nil
                continuation.resume(with: Result {
                    if let error = self.firstError { throw error }
                    if end.time != nil && frameCount == 0 { throw CocoaError(.fileWriteUnknown) }
                })
            }
        }
    }
}
