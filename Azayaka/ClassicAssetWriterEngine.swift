//
//  ClassicAssetWriterEngine.swift
//  Azayaka
//

import AVFoundation
import ScreenCaptureKit

final class ClassicAssetWriterEngine: RecordingEngine {
    private let config: RecordingConfig
    private let writerQueue = DispatchQueue(label: "com.mnpn.Azayaka.classicWriterQueue", qos: .userInitiated)

    private var writer: AVAssetWriter?
    private var vwInput: AVAssetWriterInput?
    private var awInput: AVAssetWriterInput?
    private var micInput: AVAssetWriterInput?
    private let audioEngine = AVAudioEngine()

    private var startTime: Date?
    private var isWritingSessionStarted = false
    private var isFinished = false

    init(config: RecordingConfig) {
        self.config = config
    }

    func start() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            writerQueue.async {
                do {
                    let assetWriter = try AVAssetWriter(outputURL: self.config.fileURL, fileType: self.config.fileType)
                    assetWriter.movieFragmentInterval = CMTime(seconds: 5, preferredTimescale: 600)

                    let fpsMultiplier: Double = Double(self.config.frameRate) / 8.0
                    let encoderMultiplier: Double = (self.config.videoCodec == .hevc) ? 0.5 : 0.9
                    let targetBitrate = Double(self.config.width) * Double(self.config.height) * fpsMultiplier * encoderMultiplier * self.config.videoQuality
                    var compressionSettings: [String: Any] = [
                        AVVideoAverageBitRateKey: Int(targetBitrate),
                        AVVideoExpectedSourceFrameRateKey: self.config.frameRate
                    ]
                    if self.config.fileType == .mp4 {
                        // With uneven capture timestamps, reordered frames can require a
                        // different composition offset shift in a later MP4 fragment.
                        // AVAssetWriter rejects that fragment instead of finalizing the file.
                        compressionSettings[AVVideoAllowFrameReorderingKey] = false
                    }

                    let videoSettings: [String: Any] = [
                        AVVideoCodecKey: self.config.videoCodec,
                        AVVideoWidthKey: self.config.width,
                        AVVideoHeightKey: self.config.height,
                        AVVideoCompressionPropertiesKey: compressionSettings
                    ]

                    let vwIn = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
                    vwIn.expectsMediaDataInRealTime = true
                    if assetWriter.canAdd(vwIn) {
                        assetWriter.add(vwIn)
                        self.vwInput = vwIn
                    }

                    let awIn = AVAssetWriterInput(mediaType: .audio, outputSettings: self.config.audioSettings)
                    awIn.expectsMediaDataInRealTime = true
                    if assetWriter.canAdd(awIn) {
                        assetWriter.add(awIn)
                        self.awInput = awIn
                    }

                    if self.config.recordMic {
                        let micIn = AVAssetWriterInput(mediaType: .audio, outputSettings: self.config.audioSettings)
                        micIn.expectsMediaDataInRealTime = true
                        if assetWriter.canAdd(micIn) {
                            assetWriter.add(micIn)
                            self.micInput = micIn
                        }
                    }

                    if #unavailable(macOS 15), self.config.recordMic {
                        let inputNode = self.audioEngine.inputNode
                        let format = inputNode.inputFormat(forBus: 0)
                        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                            guard let self = self, let sampleBuf = buffer.asSampleBuffer else { return }
                            self.writerQueue.async {
                                if let micInput = self.micInput, micInput.isReadyForMoreMediaData, self.isWritingSessionStarted {
                                    micInput.append(sampleBuf)
                                }
                            }
                        }
                        try self.audioEngine.start()
                    }

                    guard assetWriter.startWriting() else {
                        if let error = assetWriter.error {
                            throw error
                        } else {
                            throw NSError(domain: "Azayaka", code: -1, userInfo: [NSLocalizedDescriptionKey: "AVAssetWriter failed to start writing".local])
                        }
                    }

                    self.writer = assetWriter
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func handleSampleBuffer(_ sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        writerQueue.async { [weak self] in
            guard let self = self, !self.isFinished, let writer = self.writer else { return }

            if writer.status == .failed {
                print("AVAssetWriter failed during capture: ".local + (writer.error?.localizedDescription ?? "unknown error"))
                return
            }

            if self.config.streamType != .systemaudio {
                let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                guard pts.isValid && !pts.isIndefinite else { return }

                if writer.status == .writing && !self.isWritingSessionStarted {
                    self.startTime = Date.now
                    writer.startSession(atSourceTime: pts)
                    self.isWritingSessionStarted = true
                }

                guard self.isWritingSessionStarted else { return }
            }

            switch type {
            case .screen:
                guard let attachmentsArray = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                      let attachments = attachmentsArray.first,
                      let statusRawValue = attachments[SCStreamFrameInfo.status] as? Int,
                      let status = SCFrameStatus(rawValue: statusRawValue),
                      status == .complete else { return }

                if let vwInput = self.vwInput, vwInput.isReadyForMoreMediaData {
                    vwInput.append(sampleBuffer)
                }

            case .audio:
                if let awInput = self.awInput, awInput.isReadyForMoreMediaData {
                    awInput.append(sampleBuffer)
                }

            default:
                if #available(macOS 15.0, *) {
                    if type == .microphone {
                        if let micInput = self.micInput, micInput.isReadyForMoreMediaData {
                            micInput.append(sampleBuffer)
                        }
                    }
                }
            }
        }
    }

    func stop() async throws -> URL? {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL?, Error>) in
            writerQueue.async { [weak self] in
                guard let self = self else {
                    continuation.resume(returning: nil)
                    return
                }

                self.isFinished = true

                if #unavailable(macOS 15), self.config.recordMic {
                    self.audioEngine.inputNode.removeTap(onBus: 0)
                    self.audioEngine.stop()
                }

                guard let writer = self.writer else {
                    continuation.resume(returning: nil)
                    return
                }
                guard writer.status == .writing else {
                    continuation.resume(throwing: writer.error ?? CocoaError(.fileWriteUnknown))
                    return
                }

                writer.finishWriting {
                    if writer.status == .completed {
                        continuation.resume(returning: self.config.fileURL)
                    } else {
                        continuation.resume(throwing: writer.error ?? CocoaError(.fileWriteUnknown))
                    }
                }
            }
        }
    }
}
