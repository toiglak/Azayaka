//
//  Processing.swift
//  Azayaka
//
//  Created by Martin Persson on 2022-12-26.
//

import AVFoundation
import AVFAudio
import ScreenCaptureKit

extension AppDelegate: SCRecordingOutputDelegate {
    func initVideo(conf: SCStreamConfiguration) -> Bool { // returns "success?"
        let encoder: AVVideoCodecType = (ud.string(forKey: Preferences.kEncoder) == Encoder.h265.rawValue) ? .hevc : .h264
        let fileEnding = ud.string(forKey: Preferences.kVideoFormat) ?? "mp4"
        let fileType: AVFileType = (fileEnding == VideoFormat.mov.rawValue) ? .mov : .mp4
        
        let path = "\(getFilePath()).\(fileEnding)"
        filePath = path
        useSystemRecorder = ud.bool(forKey: Preferences.kSystemRecorder)
        if #available(macOS 15.0, *), useSystemRecorder { // sequoia+, write using SCK if desired
            let output = SCRecordingOutputConfiguration()
            output.outputURL = URL(fileURLWithPath: path)
            output.outputFileType = fileType
            output.videoCodecType = encoder

            let recOutput = SCRecordingOutput(configuration: output, delegate: self)
            recordingOutput = recOutput
            do {
                try stream?.addRecordingOutput(recOutput)
            } catch {
                alertRecordingFailure(error)
                stream = nil
                stopRecording(withError: true)
                return false
            }
        } else { // ventura & sonoma, always write using AVAssetWriter
            initClassicRecorder(conf: conf, encoder: encoder, filePath: path, fileType: fileType)
        }
        return true
    }

    func closeVideo() {
        vwInput?.markAsFinished()
        awInput?.markAsFinished()
        if recordMic {
            micInput?.markAsFinished()
            if #unavailable(macOS 15) {
                audioEngine.inputNode.removeTap(onBus: 0)
                audioEngine.stop()
            }
        }
        vW?.finishWriting {
            self.startTime = nil
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) { // stream error
        print("closing stream with error:\n".local, error,
              "\nthis might be due to the window closing or the user stopping from the sonoma ui".local)
        DispatchQueue.main.async {
            self.stream = nil
            self.stopRecording()
        }
    }
}
