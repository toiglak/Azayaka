import Foundation

@MainActor
final class RecordingAttempt {
    private(set) var stopRequested = false
    private var interruption: Error?
    private var stopWaiter: CheckedContinuation<Void, Never>?

    func requestStop(error: Error? = nil) {
        if interruption == nil { interruption = error }
        stopRequested = true
        stopWaiter?.resume()
        stopWaiter = nil
    }

    // Startup and finalization have one owner. A stop during startup wakes this
    // task after startup settles, so clearing the session can't race with start.
    func run(
        start: () async throws -> Void,
        finish: () async throws -> Void
    ) async throws {
        do {
            try await start()
            if !stopRequested {
                await withCheckedContinuation { stopWaiter = $0 }
            }
        } catch {
            if interruption == nil { interruption = error }
        }

        do {
            try await finish()
        } catch {
            if interruption == nil { interruption = error }
        }
        if let interruption { throw interruption }
    }
}
