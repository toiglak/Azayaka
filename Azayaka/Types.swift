//
//  Types.swift
//  Azayaka
//
//  Created by Martin Persson on 2022-12-27.
//

import Foundation
import KeyboardShortcuts

enum AudioQuality: Int {
    case normal = 128, good = 192, high = 256, extreme = 320
}

enum AudioFormat: String {
    case aac, alac, flac, opus
}

enum VideoFormat: String {
    case mov, mp4
}

enum Encoder: String {
    case h264, h265
}

enum StreamType: Int {
    case screen, window, systemaudio
}

enum SettingsTab: String {
    case video, audio, destination, shortcuts, other
}

enum OutputDirectoryStatus {
    case valid
    case invalid
}

enum RecordingState: Equatable {
    case idle
    case preparing
    case recording(startedAt: Date, fileURL: URL)
    case stopping
    case failed(error: Error)

    static func == (lhs: RecordingState, rhs: RecordingState) -> Bool {
        switch (lhs, rhs) {
        case (.idle, .idle), (.preparing, .preparing), (.stopping, .stopping):
            return true
        case (.recording(let lDate, let lURL), .recording(let rDate, let rURL)):
            return lDate == rDate && lURL == rURL
        case (.failed(let lErr), .failed(let rErr)):
            return lErr.localizedDescription == rErr.localizedDescription
        default:
            return false
        }
    }
}

struct RecordingConfig {
    let streamType: StreamType
    let targetDisplay: SCDisplay?
    let targetWindow: SCWindow?
    let fileURL: URL
    let fileType: AVFileType
    let videoCodec: AVVideoCodecType
    let width: Int
    let height: Int
    let frameRate: Int
    let videoQuality: Double
    let recordMic: Bool
    let audioSettings: [String: Any]
    let useSystemRecorder: Bool
    let hdrEnabled: Bool
    let showMouse: Bool
}

import ScreenCaptureKit
import AVFoundation

protocol RecordingEngine: AnyObject {
    func start() async throws
    func handleSampleBuffer(_ sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType)
    func stop() async throws -> URL?
}

extension CMSampleBuffer {
    var asPCMBuffer: AVAudioPCMBuffer? {
        try? self.withAudioBufferList { audioBufferList, _ -> AVAudioPCMBuffer? in
            guard let absd = self.formatDescription?.audioStreamBasicDescription else { return nil }
            guard let format = AVAudioFormat(standardFormatWithSampleRate: absd.mSampleRate, channels: absd.mChannelsPerFrame) else { return nil }
            return AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: audioBufferList.unsafePointer)
        }
    }
}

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



func getOutputDirectoryStatus(path: String?) -> OutputDirectoryStatus {
    guard let path = path, !path.isEmpty else {
        return .invalid
    }
    var isDir: ObjCBool = false
    let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
    if exists && isDir.boolValue && FileManager.default.isWritableFile(atPath: path) {
        return .valid
    }
    return .invalid
}


struct GHRelease: Decodable {
    let tag_name: String
}

extension KeyboardShortcuts.Name {
    static let recordSystemAudio = Self("recordSystemAudio")
    static let recordCurrentWindow = Self("recordCurrentWindow")
    static let recordCurrentDisplay = Self("recordCurrentDisplay")
}

// https://stackoverflow.com/a/73232453
extension utsname {
    static var sMachine: String {
        var utsname = utsname()
        uname(&utsname)
        return withUnsafePointer(to: &utsname.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(_SYS_NAMELEN)) {
                String(cString: $0)
            }
        }
    }
    static var isAppleSilicon: Bool {
        sMachine == "arm64"
    }
}
