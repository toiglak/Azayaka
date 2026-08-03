//
//  SystemEngine.swift
//  Azayaka
//

import Foundation
import ScreenCaptureKit
import AVFoundation

final class SystemEngine: NSObject, RecordingEngine, SCRecordingOutputDelegate {
    let config: RecordingConfig
    private(set) var recordingOutput: Any? // SCRecordingOutput on macOS 15+

    init(config: RecordingConfig) {
        self.config = config
    }

    func start() async throws {
        if #available(macOS 15.0, *) {
            let outputConfig = SCRecordingOutputConfiguration()
            outputConfig.outputURL = config.fileURL
            outputConfig.outputFileType = config.fileType
            outputConfig.videoCodecType = config.videoCodec

            let output = SCRecordingOutput(configuration: outputConfig, delegate: self)
            self.recordingOutput = output
        } else {
            throw NSError(domain: "Azayaka", code: -1, userInfo: [NSLocalizedDescriptionKey: "System recorder requires macOS 15.0 or later".local])
        }
    }

    func attach(to stream: SCStream) throws {
        if #available(macOS 15.0, *), let recOutput = recordingOutput as? SCRecordingOutput {
            try stream.addRecordingOutput(recOutput)
        }
    }

    func handleSampleBuffer(_ sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        // System recorder handles sample buffers internally via ScreenCaptureKit.
    }

    func stop() async throws -> URL? {
        recordingOutput = nil
        return config.fileURL
    }

    @available(macOS 15.0, *)
    var recordedDuration: CMTime {
        (recordingOutput as? SCRecordingOutput)?.recordedDuration ?? .zero
    }

    @available(macOS 15.0, *)
    var recordedFileSize: Int64 {
        if let recOutput = recordingOutput as? SCRecordingOutput {
            return Int64(recOutput.recordedFileSize)
        }
        return 0
    }
}
