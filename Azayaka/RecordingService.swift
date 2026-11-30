import AppKit

enum RecordingState: Equatable {
    case idle
    case countdown
    case preparing
    case recording(startedAt: TimeInterval)
    case stopping
}

@MainActor
final class RecordingService {
    static let shared = RecordingService()

    private(set) var state: RecordingState = .idle {
        didSet { onStateChange?() }
    }
    private(set) var targetName: String?
    var onStateChange: (() -> Void)?
    var onRecordingSaved: ((URL, Bool) -> Void)?

    private var attempt: RecordingAttempt?
    private var session: RecordingSession?
    private var task: Task<Void, Never>?

    private init() {}

    var isBusy: Bool { state != .idle }

    func startRecording(_ request: RecordingRequest) {
        guard !isBusy else { return }
        let attempt = RecordingAttempt()
        self.attempt = attempt
        targetName = request.target.name
        task = Task { await record(request, attempt: attempt) }
        state = request.settings.countdown > 0 ? .countdown : .preparing
    }

    func stopRecording() async {
        attempt?.requestStop()
        if state == .countdown { CountdownManager.shared.finishCountdown(startRecording: false) }
        await task?.value
    }

    private func record(_ request: RecordingRequest, attempt: RecordingAttempt) async {
        defer {
            session = nil
            self.attempt = nil
            task = nil
            targetName = nil
            state = .idle
        }

        guard !attempt.stopRequested else { return }
        if state == .countdown {
            guard await CountdownManager.shared.showCountdown(request.settings.countdown), !attempt.stopRequested else { return }
            state = .preparing
        }

        guard let directory = outputDirectory(at: request.settings.directory) else { return }
        guard !attempt.stopRequested else { return }

        var started = false
        do {
            let session = try RecordingSession(request: request, directory: directory) { [weak attempt] error in
                attempt?.requestStop(error: error)
            }
            self.session = session
            try await attempt.run {
                started = try await session.start { !attempt.stopRequested }
                if started && !attempt.stopRequested {
                    state = .recording(startedAt: ProcessInfo.processInfo.systemUptime)
                }
            } finish: {
                if started { state = .stopping }
                try await session.finish()
            }

            guard started else {
                session.destination.discardStaging()
                return
            }
            let url = try session.destination.publish()
            onRecordingSaved?(url, request.settings.copyToClipboard)
        } catch {
            let destination = session?.destination
            session = nil
            let partial = destination?.preservePartial()
            alertRecordingFailure(error, whileSaving: started, partial: partial)
        }
    }

    func getRecordingLength() -> String {
        guard case .recording(let startedAt) = state else { return "--:--" }

        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.minute, .second]
        formatter.zeroFormattingBehavior = .pad
        formatter.unitsStyle = .positional
        let duration = session?.recordedDuration ?? (ProcessInfo.processInfo.systemUptime - startedAt)
        return formatter.string(from: duration) ?? "Unknown".local
    }

    func getRecordingSize() -> String {
        guard let bytes = session?.recordedBytes else { return "Unknown".local }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    private func outputDirectory(at path: String?) -> URL? {
        if let path, getOutputDirectoryStatus(path: path) == .valid {
            return URL(fileURLWithPath: path, isDirectory: true)
        }

        let folderName = path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
        let alert = NSAlert()
        alert.messageText = "Output directory issue!".local
        alert.informativeText = folderName.isEmpty
            ? "There is an issue with the output directory. Please select a valid output directory in Preferences.".local
            : String(format: "The output directory “%@” could not be accessed. It may have been moved, removed, or is invalid.\n\nPlease select a valid output directory in Preferences.".local, folderName)
        alert.addButton(withTitle: "Open Preferences".local)
        alert.addButton(withTitle: "Cancel".local)
        alert.alertStyle = .warning

        if alert.runModal() == .alertFirstButtonReturn {
            (NSApp.delegate as? AppDelegate)?.openPreferencesTab(.destination)
        }
        return nil
    }

    private func alertRecordingFailure(_ error: Error, whileSaving: Bool, partial: URL?) {
        let alert = NSAlert()
        alert.messageText = "Capture failed!".local
        if whileSaving {
            let reason = (error as NSError).localizedFailureReason ?? error.localizedDescription
            alert.informativeText = String(format: "Couldn't save the full recording:\n“%@”".local, reason)
        } else {
            alert.informativeText = String(format: "Couldn't start the recording:\n“%@”\n\nIt is possible that the recording settings, such as HDR or the encoder, are not compatible with your device.\n\nPlease check Azayaka's preferences.".local, error.localizedDescription)
        }
        if let partial {
            alert.informativeText += "\n\n" + String(format: "A partial recording was kept.\n%@".local, partial.path)
            alert.addButton(withTitle: "Show in Finder".local)
        }
        alert.addButton(withTitle: "Okay".local)
        alert.alertStyle = .critical
        if alert.runModal() == .alertFirstButtonReturn, let partial {
            NSWorkspace.shared.activateFileViewerSelecting([partial])
        }
    }
}
