import Darwin
import Foundation

struct RecordingDestination {
    let stagingURL: URL

    private let directory: URL
    private let stagingDirectory: URL
    private let name: String
    private let fileExtension: String

    init(directory: URL, name: String, fileExtension: String) throws {
        self.directory = directory
        self.name = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: "\0", with: "-")
        self.fileExtension = fileExtension
        let stagingDirectory = directory.appendingPathComponent("Azayaka In Progress \(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: false)
        self.stagingDirectory = stagingDirectory
        stagingURL = stagingDirectory.appendingPathComponent("Recording").appendingPathExtension(fileExtension)
    }

    func publish() throws -> URL {
        try moveStagedRecording(nameSuffix: "")
    }

    func preservePartial() -> URL? {
        let fileManager = FileManager.default
        do {
            let attributes = try fileManager.attributesOfItem(atPath: stagingURL.path)
            if let size = attributes[.size] as? NSNumber, size.int64Value > 0 {
                return (try? moveStagedRecording(nameSuffix: " (Partial)")) ?? stagingURL
            }
        } catch {
            // A writer that failed before creating the file leaves an empty staging directory.
            if fileManager.fileExists(atPath: stagingURL.path) { return stagingURL }
        }
        discardStaging()
        return nil
    }

    func discardStaging() {
        try? FileManager.default.removeItem(at: stagingDirectory)
    }

    private func moveStagedRecording(nameSuffix: String) throws -> URL {
        var index = 1
        while true {
            let suffix = nameSuffix + (index == 1 ? "" : " (\(index))") + "." + fileExtension
            var availableBytes = Int(NAME_MAX) - suffix.utf8.count
            let stem = name.prefix { character in
                availableBytes -= String(character).utf8.count
                return availableBytes >= 0
            }
            let target = directory.appendingPathComponent((stem.isEmpty ? "Recording" : String(stem)) + suffix)
            // Check for collisions atomically with the rename, including files
            // created after recording started or by another app instance.
            if renamex_np(stagingURL.path, target.path, UInt32(RENAME_EXCL)) == 0 {
                discardStaging()
                return target
            }
            let error = POSIXErrorCode(rawValue: errno) ?? .EIO
            guard error == .EEXIST else { throw POSIXError(error) }
            index += 1
        }
    }
}
