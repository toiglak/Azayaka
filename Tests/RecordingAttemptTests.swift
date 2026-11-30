import Foundation

@MainActor
enum RecordingAttemptTests {
    static func run() async throws {
        try await stopDuringStartupWaitsForFinalization()
        try await startupFailureStillFinalizes()
        try await interruptionIsReportedAfterFinalization()
    }

    private static func stopDuringStartupWaitsForFinalization() async throws {
        let attempt = RecordingAttempt()
        let (enteredStartup, entered) = AsyncStream<Void>.makeStream()
        var finishStartup: CheckedContinuation<Void, Never>?
        var events: [String] = []
        let recording = Task {
            try await attempt.run {
                await withCheckedContinuation { continuation in
                    finishStartup = continuation
                    entered.yield(())
                }
                events.append("started")
            } finish: {
                events.append("finished")
            }
        }

        for await _ in enteredStartup { break }
        attempt.requestStop()
        try expect(events.isEmpty)
        try require(finishStartup).resume()
        try await recording.value
        try expect(events == ["started", "finished"])
    }

    private static func startupFailureStillFinalizes() async throws {
        let attempt = RecordingAttempt()
        var finalized = false
        do {
            try await attempt.run {
                throw CocoaError(.fileReadNoPermission)
            } finish: {
                finalized = true
                throw CocoaError(.fileWriteUnknown)
            }
            throw TestFailure("The startup error was lost")
        } catch let error as CocoaError {
            try expect(error.code == .fileReadNoPermission)
        }
        try expect(finalized)
    }

    private static func interruptionIsReportedAfterFinalization() async throws {
        let attempt = RecordingAttempt()
        var finalized = false
        do {
            try await attempt.run {
                attempt.requestStop(error: CocoaError(.fileReadUnknown))
            } finish: {
                finalized = true
            }
            throw TestFailure("The capture interruption was lost")
        } catch let error as CocoaError {
            try expect(error.code == .fileReadUnknown)
        }
        try expect(finalized)
    }
}
