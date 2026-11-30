import Foundation

struct TestFailure: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}

func expect(
    _ condition: @autoclosure () throws -> Bool,
    file: StaticString = #fileID, line: UInt = #line
) throws {
    guard try condition() else { throw TestFailure("\(file):\(line) expectation failed") }
}

func require<T>(_ value: T?, file: StaticString = #fileID, line: UInt = #line) throws -> T {
    guard let value else { throw TestFailure("\(file):\(line) expected a value") }
    return value
}

@main
struct RecordingTests {
    static func main() async {
        do {
            try RecordingDestinationTests.run()
            print("Passed recording destination tests")
            try await RecordingAttemptTests.run()
            print("Passed recording lifecycle tests")
            try await ClassicWriterTests.run()
            print("Passed Classic writer tests")
        } catch {
            FileHandle.standardError.write(Data("Recording tests failed: \(error)\n".utf8))
            exit(1)
        }
    }
}
