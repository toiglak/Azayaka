import AVFoundation
import OSLog
import ScreenCaptureKit

final class ClassicAssetWriterEngine: NSObject, RecordingEngine, SCStreamOutput, @unchecked Sendable {
    private let url: URL
    private let fileType: AVFileType
    private let videoSettings: [String: Any]
    private let audioSettings: [String: Any]
    private let frameDuration: CMTime
    private let recordMic: Bool
    private let onFailure: RecordingFailureHandler
    // Writer state and ScreenCaptureKit output share a serial queue.
    let sampleQueue = DispatchQueue(label: "dev.mnpn.Azayaka.classic", qos: .userInitiated)
    private let log = Logger(subsystem: "dev.mnpn.Azayaka", category: "Recording")

    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var micInput: AVAssetWriterInput?
    private var microphone: AVAudioEngine?
    private var sessionStarted = false
    private var finishing = false
    private var firstError: Error?
    private var lastVideoSample: CMSampleBuffer?
    private var droppedVideo = 0
    private var droppedAudio = 0

    init(
        url: URL, fileType: AVFileType, codec: AVVideoCodecType, width: Int, height: Int, frameRate: Int32,
        quality: Double, audioSettings: [String: Any], recordMic: Bool, onFailure: @escaping RecordingFailureHandler
    ) {
        self.url = url
        self.fileType = fileType
        self.audioSettings = audioSettings
        self.recordMic = recordMic
        self.onFailure = onFailure
        frameDuration = CMTime(value: 1, timescale: frameRate)

        let encoderMultiplier = codec == .hevc ? 0.5 : 0.9
        let targetBitrate = Double(width) * Double(height) * (Double(frameRate) / 8) * encoderMultiplier * quality
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: Int(targetBitrate),
            AVVideoExpectedSourceFrameRateKey: frameRate
        ]
        if fileType == .mp4 {
            // Uneven capture timestamps can give reordered frames a different
            // composition offset shift in a later fragment, which MP4 rejects.
            compression[AVVideoAllowFrameReorderingKey] = false
        }
        videoSettings = [
            AVVideoCodecKey: codec, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: compression
        ]
    }

    @MainActor func prepare(stream: SCStream) async throws {
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sampleQueue)
        if #available(macOS 15, *), recordMic {
            try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: sampleQueue)
        }
        try await startWriter()
    }

    func startWriter() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            sampleQueue.async {
                continuation.resume(with: Result { try self.prepareWriter() })
            }
        }
    }

    private func prepareWriter() throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: fileType)
        writer.movieFragmentInterval = CMTime(seconds: 5, preferredTimescale: 600)
        videoInput = try addInput(to: writer, type: .video, settings: videoSettings)
        audioInput = try addInput(to: writer, type: .audio, settings: audioSettings)
        if recordMic { micInput = try addInput(to: writer, type: .audio, settings: audioSettings) }
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        self.writer = writer
        if #unavailable(macOS 15), recordMic { try startMicrophone() }
    }

    private func addInput(to writer: AVAssetWriter, type: AVMediaType, settings: [String: Any]) throws -> AVAssetWriterInput {
        guard writer.canApply(outputSettings: settings, forMediaType: type) else { throw CocoaError(.fileWriteUnknown) }
        let input = AVAssetWriterInput(mediaType: type, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else { throw CocoaError(.fileWriteUnknown) }
        writer.add(input)
        return input
    }

    private func startMicrophone() throws {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.inputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { throw CocoaError(.fileReadUnknown) }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, time in
            guard let self, time.isHostTimeValid,
                  let sample = buffer.makeSampleBuffer(at: CMClockMakeHostTimeFromSystemUnits(time.hostTime)) else { return }
            self.sampleQueue.async { self.append(sample, to: self.micInput, video: false) }
        }
        microphone = engine
        try engine.start()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        switch type {
        case .screen:
            guard sample.imageBuffer != nil,
                  let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                  let rawStatus = attachments.first?[.status] as? Int,
                  let status = SCFrameStatus(rawValue: rawStatus),
                  status == .complete || status == .started else { return }
            appendVideo(sample)
        case .audio:
            appendAudio(sample)
        case .microphone:
            append(sample, to: micInput, video: false)
        @unknown default:
            break
        }
    }

    func appendVideo(_ sample: CMSampleBuffer) {
        append(sample, to: videoInput, video: true)
    }

    func appendAudio(_ sample: CMSampleBuffer) {
        append(sample, to: audioInput, video: false)
    }

    private func append(_ sample: CMSampleBuffer, to input: AVAssetWriterInput?, video: Bool) {
        guard !finishing, firstError == nil, sample.isValid, sample.presentationTimeStamp.isNumeric,
              let input, let writer else { return }
        if writer.status == .failed {
            fail(writer.error ?? CocoaError(.fileWriteUnknown))
            return
        }
        if !sessionStarted {
            writer.startSession(atSourceTime: sample.presentationTimeStamp)
            sessionStarted = true
        }
        if input.isReadyForMoreMediaData && input.append(sample) {
            if video { lastVideoSample = sample }
        } else if writer.status == .failed {
            fail(writer.error ?? CocoaError(.fileWriteUnknown))
        } else if video {
            droppedVideo += 1
        } else {
            droppedAudio += 1
        }
    }

    private func fail(_ error: Error) {
        firstError = error
        Task { @MainActor [onFailure] in onFailure(error) }
    }

    @MainActor func finish(_ end: CaptureEnd, stream: SCStream) async throws {
        try await finishWriter(at: end.time)
    }

    func finishWriter(at endTime: CMTime?) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            sampleQueue.async {
                self.finishing = true
                self.microphone?.inputNode.removeTap(onBus: 0)
                self.microphone?.stop()
                self.microphone = nil
                if self.droppedVideo > 0 || self.droppedAudio > 0 {
                    self.log.notice("Encoder dropped \(self.droppedVideo) video and \(self.droppedAudio) audio buffers")
                }

                guard let writer = self.writer else {
                    continuation.resume()
                    return
                }
                guard writer.status == .writing else {
                    continuation.resume(throwing: self.firstError ?? writer.error ?? CocoaError(.fileWriteUnknown))
                    return
                }
                guard let endTime else {
                    writer.cancelWriting()
                    continuation.resume()
                    return
                }
                guard self.sessionStarted else {
                    writer.cancelWriting()
                    continuation.resume(throwing: CocoaError(.fileWriteUnknown))
                    return
                }

                self.audioInput?.markAsFinished()
                self.micInput?.markAsFinished()
                self.finishVideo(writer, endTime: endTime, deadline: .now() + 1, continuation: continuation)
            }
        }
    }

    private func finishVideo(
        _ writer: AVAssetWriter, endTime: CMTime, deadline: DispatchTime,
        continuation: CheckedContinuation<Void, Error>
    ) {
        guard writer.status == .writing else {
            continuation.resume(throwing: writer.error ?? CocoaError(.fileWriteUnknown))
            return
        }
        var tailError: Error?
        if let sample = lastVideoSample, let input = videoInput {
            let tailTime = endTime - frameDuration
            if tailTime > sample.presentationTimeStamp {
                if !input.isReadyForMoreMediaData && DispatchTime.now() < deadline {
                    sampleQueue.asyncAfter(deadline: .now() + .milliseconds(10)) {
                        self.finishVideo(writer, endTime: endTime, deadline: deadline, continuation: continuation)
                    }
                    return
                }
                // Retain one capture surface and repeat its image at the stop time
                // so idle windows keep their final image through the movie's end.
                var timing = CMSampleTimingInfo(duration: frameDuration, presentationTimeStamp: tailTime, decodeTimeStamp: .invalid)
                var tail: CMSampleBuffer?
                if !input.isReadyForMoreMediaData || CMSampleBufferCreateCopyWithNewTiming(
                    allocator: kCFAllocatorDefault, sampleBuffer: sample, sampleTimingEntryCount: 1,
                    sampleTimingArray: &timing, sampleBufferOut: &tail
                ) != noErr || tail.map({ input.append($0) }) != true {
                    tailError = writer.error ?? CocoaError(.fileWriteUnknown)
                }
            }
        } else {
            tailError = CocoaError(.fileWriteUnknown)
        }
        lastVideoSample = nil
        guard writer.status == .writing else {
            continuation.resume(throwing: writer.error ?? CocoaError(.fileWriteUnknown))
            return
        }

        writer.endSession(atSourceTime: endTime)
        let failure = firstError ?? tailError
        writer.finishWriting {
            if writer.status == .completed, failure == nil {
                continuation.resume()
            } else {
                continuation.resume(throwing: failure ?? writer.error ?? CocoaError(.fileWriteUnknown))
            }
        }
    }
}
