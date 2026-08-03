//
//  AudioFileEngine.swift
//  Azayaka
//

import AVFAudio
import ScreenCaptureKit

final class AudioFileEngine: RecordingEngine {
    private let config: RecordingConfig
    private let audioQueue = DispatchQueue(label: "com.mnpn.Azayaka.audioQueue", qos: .userInitiated)
    private var audioFile: AVAudioFile?

    init(config: RecordingConfig) {
        self.config = config
    }

    func start() async throws {
        let fileURL = config.fileURL
        let settings = config.audioSettings
        audioFile = try AVAudioFile(forWriting: fileURL, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    func handleSampleBuffer(_ sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        audioQueue.async { [weak self] in
            guard let self = self, let samples = sampleBuffer.asPCMBuffer else { return }
            do {
                try self.audioFile?.write(from: samples)
            } catch {
                print("Audio file writing failed: ".local, error.localizedDescription)
            }
        }
    }

    func stop() async throws -> URL? {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL?, Error>) in
            audioQueue.async { [weak self] in
                guard let self = self else {
                    continuation.resume(returning: nil)
                    return
                }
                self.audioFile = nil
                continuation.resume(returning: self.config.fileURL)
            }
        }
    }
}
