//
//  Types.swift
//  Azayaka
//
//  Created by Martin Persson on 2022-12-27.
//

import Foundation
import AVFoundation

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

enum SettingsTab: String {
    case video, audio, destination, shortcuts, other
}

enum OutputDirectoryStatus {
    case valid
    case invalid
}
extension AVAudioPCMBuffer {
    func makeSampleBuffer(at presentationTime: CMTime) -> CMSampleBuffer? {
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
            presentationTimeStamp: presentationTime,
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

extension String {
    var local: String { NSLocalizedString(self, comment: "") }
}
