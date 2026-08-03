//
//  ClassicProcessing.swift
//  Azayaka
//
//  Created by Martin Persson on 2024-08-08.
//

import ScreenCaptureKit

// This file contains code related to the "classic" recorder. It uses an
// AVAssetWriter instead of the ScreenCaptureKit recorder found in macOS Sequoia.
// System audio-only recording still uses this.

extension AppDelegate {
    func initClassicRecorder(conf: SCStreamConfiguration, encoder: AVVideoCodecType, filePath: String, fileType: AVFileType) {
        startTime = nil

        vW = try? AVAssetWriter.init(outputURL: URL(fileURLWithPath: filePath), fileType: fileType)
        vW?.movieFragmentInterval = CMTime(seconds: 5, preferredTimescale: 600)

        let fpsMultiplier: Double = Double(ud.integer(forKey: Preferences.kFrameRate))/8
        let encoderMultiplier: Double = encoder == .hevc ? 0.5 : 0.9
        let targetBitrate = (Double(conf.width) * Double(conf.height) * fpsMultiplier * encoderMultiplier * ud.double(forKey: Preferences.kVideoQuality))
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: encoder,
            AVVideoWidthKey: conf.width,
            AVVideoHeightKey: conf.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: Int(targetBitrate),
                AVVideoExpectedSourceFrameRateKey: ud.integer(forKey: Preferences.kFrameRate)
            ] as [String : Any]
        ]
        let vwIn = AVAssetWriterInput(mediaType: AVMediaType.video, outputSettings: videoSettings)
        let awIn = AVAssetWriterInput(mediaType: AVMediaType.audio, outputSettings: audioSettings)
        vwIn.expectsMediaDataInRealTime = true
        awIn.expectsMediaDataInRealTime = true
        self.vwInput = vwIn
        self.awInput = awIn
        
        if let writer = vW, writer.canAdd(vwIn) {
            writer.add(vwIn)
        }
        
        if let writer = vW, writer.canAdd(awIn) {
            writer.add(awIn)
        }
        
        recordMic = ud.bool(forKey: Preferences.kRecordMic)
        if recordMic {
            let micIn = AVAssetWriterInput(mediaType: AVMediaType.audio, outputSettings: audioSettings)
            micIn.expectsMediaDataInRealTime = true
            self.micInput = micIn
            
            if let writer = vW, writer.canAdd(micIn) {
                writer.add(micIn)
            }
        }

        // on macOS 15, the system recorder will handle mic recording directly with SCK + AVAssetWriter
        if #unavailable(macOS 15), recordMic {
            let input = audioEngine.inputNode
            input.installTap(onBus: 0, bufferSize: 1024, format: input.inputFormat(forBus: 0)) { [self] (buffer, time) in
                if let micInput = micInput, micInput.isReadyForMoreMediaData, startTime != nil, let sampleBuf = buffer.asSampleBuffer {
                    micInput.append(sampleBuf)
                }
            }
            try? audioEngine.start()
        }

        vW?.startWriting()
    }
    
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of outputType: SCStreamOutputType) {
        guard (streamType == .systemaudio || !useSystemRecorder) && sampleBuffer.isValid else { return }

        if let writer = vW, writer.status == .failed {
            print("AVAssetWriter failed during capture: ".local + (writer.error?.localizedDescription ?? "unknown error"))
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.stream != nil else { return }
                if let error = writer.error {
                    self.alertRecordingFailure(error)
                }
                self.stopRecording(withError: true)
            }
            return
        }

        if streamType != .systemaudio {
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            guard pts.isValid && !pts.isIndefinite else { return }

            objc_sync_enter(self)
            if let writer = vW, writer.status == .writing, startTime == nil {
                startTime = Date.now
                writer.startSession(atSourceTime: pts)
            }
            objc_sync_exit(self)

            guard startTime != nil else { return }
        }

        switch outputType {
            case .screen:
                if screen == nil && window == nil { break }
                guard let attachmentsArray = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                      let attachments = attachmentsArray.first else { return }
                guard let statusRawValue = attachments[SCStreamFrameInfo.status] as? Int,
                      let status = SCFrameStatus(rawValue: statusRawValue),
                      status == .complete else { return }

                if let vwInput = vwInput, vwInput.isReadyForMoreMediaData {
                    vwInput.append(sampleBuffer)
                }
                break

            case .audio:
                if streamType == .systemaudio { // write directly to file if not video recording
                    guard let samples = sampleBuffer.asPCMBuffer else { return }
                    do {
                        try audioFile?.write(from: samples)
                    }
                    catch { assertionFailure("audio file writing issue".local) }
                } else { // otherwise send the audio data to AVAssetWriter
                    if let awInput = awInput, awInput.isReadyForMoreMediaData {
                        awInput.append(sampleBuffer)
                    }
                }
            case .microphone: // only available on sequoia - older versions will use AVAudioEngine
                if streamType != .systemaudio {
                    if let micInput = micInput, micInput.isReadyForMoreMediaData {
                        micInput.append(sampleBuffer)
                    }
                }
            @unknown default:
                assertionFailure("unknown stream type".local)
        }
    }
}

// https://developer.apple.com/documentation/screencapturekit/capturing_screen_content_in_macos
// For Sonoma updated to https://developer.apple.com/forums/thread/727709
extension CMSampleBuffer {
    var asPCMBuffer: AVAudioPCMBuffer? {
        try? self.withAudioBufferList { audioBufferList, _ -> AVAudioPCMBuffer? in
            guard let absd = self.formatDescription?.audioStreamBasicDescription else { return nil }
            guard let format = AVAudioFormat(standardFormatWithSampleRate: absd.mSampleRate, channels: absd.mChannelsPerFrame) else { return nil }
            return AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: audioBufferList.unsafePointer)
        }
    }
}

// Based on https://gist.github.com/aibo-cora/c57d1a4125e145e586ecb61ebecff47c
extension AVAudioPCMBuffer {
    var asSampleBuffer: CMSampleBuffer? {
        let asbd = self.format.streamDescription
        var sampleBuffer: CMSampleBuffer? = nil
        var format: CMFormatDescription? = nil

        guard CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &format
        ) == noErr else { return nil }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: Int32(asbd.pointee.mSampleRate)),
            presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
            decodeTimeStamp: .invalid
        )

        guard CMSampleBufferCreate(
            allocator: kCFAllocatorDefault,
            dataBuffer: nil,
            dataReady: false,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: format,
            sampleCount: CMItemCount(self.frameLength),
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 0,
            sampleSizeArray: nil,
            sampleBufferOut: &sampleBuffer
        ) == noErr else { return nil }

        guard let sBuf = sampleBuffer, CMSampleBufferSetDataBufferFromAudioBufferList(
            sBuf,
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: 0,
            bufferList: self.mutableAudioBufferList
        ) == noErr else { return nil }

        return sampleBuffer
    }
}
