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
