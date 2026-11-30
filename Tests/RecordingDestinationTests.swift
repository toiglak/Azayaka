import Foundation

enum RecordingDestinationTests {
    static func run() throws {
        try testExistingRecordingSurvivesPublication()
        try testFailedRecordingKeepsPartialAndAvoidsExistingPartial()
        try testFilenameStaysInDestinationAndFitsFilesystem()
    }

    private static func testExistingRecordingSurvivesPublication() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let existing = directory.appendingPathComponent("Meeting.m4a")
        try Data("first take".utf8).write(to: existing)

        let destination = RecordingDestination(directory: directory, name: "Meeting", fileExtension: "m4a")
        try expect(destination.stagingURL.lastPathComponent == "Meeting-partial.m4a")
        let secondTake = Data("second take".utf8)
        try secondTake.write(to: destination.stagingURL)
        let saved = try destination.publish()

        try expect(saved.lastPathComponent == "Meeting (2).m4a")
        try expect(try Data(contentsOf: existing) == Data("first take".utf8))
        try expect(try Data(contentsOf: saved) == secondTake)
        try expect(!FileManager.default.fileExists(atPath: destination.stagingURL.path))
    }

    private static func testFailedRecordingKeepsPartialAndAvoidsExistingPartial() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = RecordingDestination(directory: directory, name: "Meeting", fileExtension: "mp4")
        let media = Data("recoverable bytes".utf8)
        try media.write(to: first.stagingURL)

        let second = RecordingDestination(directory: directory, name: "Meeting", fileExtension: "mp4")
        try expect(first.stagingURL != second.stagingURL)
        try Data().write(to: second.stagingURL)

        let partial = try require(first.preservePartial())
        try expect(partial.lastPathComponent == "Meeting-partial.mp4")
        try expect(try Data(contentsOf: partial) == media)
        try expect(second.preservePartial() == nil)
        try expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == [partial.lastPathComponent])
    }

    private static func testFilenameStaysInDestinationAndFitsFilesystem() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let name = "../" + String(repeating: "録", count: 100)
        let destination = RecordingDestination(directory: directory, name: name, fileExtension: "m4a")
        try expect(destination.stagingURL.lastPathComponent.utf8.count <= 255)
        try Data([1]).write(to: destination.stagingURL)
        let saved = try destination.publish()

        try expect(saved.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL)
        try expect(saved.lastPathComponent.utf8.count <= 255)
        try expect(saved.pathExtension == "m4a")
    }

    private static func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory
    }
}
