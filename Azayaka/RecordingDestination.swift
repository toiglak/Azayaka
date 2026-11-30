import Darwin
import Foundation

struct RecordingDestination {
    let stagingURL: URL

    private let directory: URL
    private let name: String
    private let fileExtension: String

    init(directory: URL, name: String, fileExtension: String) {
        self.directory = directory
        let cleanName = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: "\0", with: "-")
        self.name = cleanName.isEmpty ? "Recording" : cleanName
        self.fileExtension = fileExtension

        var index = 1
        while true {
            let candidate = Self.makeURL(directory: directory, name: self.name, nameSuffix: "-partial", index: index, fileExtension: fileExtension)
            if !FileManager.default.fileExists(atPath: candidate.path) {
                stagingURL = candidate
                return
            }
            index += 1
        }
    }

    func publish() throws -> URL {
        var index = 1
        while true {
            let target = Self.makeURL(directory: directory, name: name, nameSuffix: "", index: index, fileExtension: fileExtension)
            // Check for collisions atomically with the rename, including files
            // created after recording started or by another app instance.
            if renamex_np(stagingURL.path, target.path, UInt32(RENAME_EXCL)) == 0 {
                return target
            }
            let error = POSIXErrorCode(rawValue: errno) ?? .EIO
            guard error == .EEXIST else { throw POSIXError(error) }
            index += 1
        }
    }

    func preservePartial() -> URL? {
        if let size = (try? FileManager.default.attributesOfItem(atPath: stagingURL.path)[.size]) as? NSNumber,
           size.int64Value > 0 {
            return stagingURL
        }
        discardStaging()
        return nil
    }

    func discardStaging() {
        try? FileManager.default.removeItem(at: stagingURL)
    }

    private static func makeURL(directory: URL, name: String, nameSuffix: String, index: Int, fileExtension: String) -> URL {
        let suffix = nameSuffix + (index == 1 ? "" : " (\(index))") + "." + fileExtension
        var availableBytes = Int(NAME_MAX) - suffix.utf8.count
        let stem = name.prefix { character in
            availableBytes -= String(character).utf8.count
            return availableBytes >= 0
        }
        return directory.appendingPathComponent((stem.isEmpty ? "Recording" : String(stem)) + suffix)
    }
}
