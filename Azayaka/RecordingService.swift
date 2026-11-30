//
//  RecordingService.swift
//  Azayaka
//

import AppKit
import AVFoundation
import ScreenCaptureKit
import UserNotifications

@MainActor
final class RecordingService: NSObject, ObservableObject, SCStreamDelegate, SCStreamOutput {
    static let shared = RecordingService()

    @Published private(set) var state: RecordingState = .idle
    private(set) nonisolated(unsafe) var activeEngine: RecordingEngine?
    private(set) var stream: SCStream?
    private(set) var activeConfig: RecordingConfig?

    private let sampleHandlerQueue = DispatchQueue(label: "com.mnpn.Azayaka.sampleHandlerQueue", qos: .userInitiated)

    private override init() {
        super.init()
    }

    var isRecording: Bool {
        if case .recording = state { return true }
        if case .preparing = state { return true }
        return false
    }

    func startRecording(type: StreamType, targetDisplay: SCDisplay?, targetWindow: SCWindow?, availableContent: SCShareableContent?) async {
        guard state == .idle else { return }
        state = .preparing

        guard validateOutputDirectory() else {
            state = .idle
            return
        }

        guard let fileURL = getFilePath(for: type) else {
            alertRecordingFailure(NSError(domain: "Azayaka", code: -1, userInfo: [NSLocalizedDescriptionKey: "Invalid file output path".local]))
            state = .idle
            return
        }

        guard let filter = createContentFilter(streamType: type, targetDisplay: targetDisplay, targetWindow: targetWindow, availableContent: availableContent) else {
            alertRecordingFailure(NSError(domain: "Azayaka", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to create content filter".local]))
            state = .idle
            return
        }

        let ud = UserDefaults.standard
        let audioOnly = (type == .systemaudio)
        let (streamConf, width, height) = createStreamConfig(streamType: type, filter: filter, targetDisplay: targetDisplay, targetWindow: targetWindow, availableContent: availableContent)

        let encoder: AVVideoCodecType = (ud.string(forKey: Preferences.kEncoder) == Encoder.h265.rawValue) ? .hevc : .h264
        let fileEnding = ud.string(forKey: Preferences.kVideoFormat) ?? "mp4"
        let fileType: AVFileType = (fileEnding == VideoFormat.mov.rawValue) ? .mov : .mp4
        let useSystemRecorder = ud.bool(forKey: Preferences.kSystemRecorder)

        let config = RecordingConfig(
            streamType: type,
            targetDisplay: targetDisplay,
            targetWindow: targetWindow,
            fileURL: fileURL,
            fileType: fileType,
            videoCodec: encoder,
            width: width,
            height: height,
            frameRate: ud.integer(forKey: Preferences.kFrameRate),
            videoQuality: ud.double(forKey: Preferences.kVideoQuality),
            recordMic: ud.bool(forKey: Preferences.kRecordMic),
            audioSettings: getAudioSettings(),
            useSystemRecorder: useSystemRecorder,
            hdrEnabled: ud.bool(forKey: Preferences.kEnableHDR),
            showMouse: ud.bool(forKey: Preferences.kShowMouse)
        )
        self.activeConfig = config

        let engine: RecordingEngine
        if audioOnly {
            engine = AudioFileEngine(config: config)
        } else if #available(macOS 15.0, *), useSystemRecorder {
            engine = SystemEngine(config: config)
        } else {
            engine = ClassicAssetWriterEngine(config: config)
        }
        self.activeEngine = engine

        do {
            try await engine.start()

            let newStream = SCStream(filter: filter, configuration: streamConf, delegate: self)
            try newStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleHandlerQueue)
            try newStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sampleHandlerQueue)
            if #available(macOS 15.0, *), streamConf.captureMicrophone {
                try newStream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: sampleHandlerQueue)
            }

            if let sysEngine = engine as? SystemEngine {
                try sysEngine.attach(to: newStream)
            }

            try await newStream.startCapture()
            self.stream = newStream
            self.state = .recording(startedAt: Date.now, fileURL: fileURL)
        } catch {
            alertRecordingFailure(error)
            await cleanupFailedStart()
        }
    }

    func stopRecording(withError: Bool = false) async {
        guard state != .idle && state != .stopping else { return }
        state = .stopping

        if let stream = stream {
            do {
                try await stream.stopCapture()
            } catch {
                print("Error stopping capture: ".local, error.localizedDescription)
            }
            self.stream = nil
        }

        var savedURL: URL? = nil
        var saveError: Error?
        if let engine = activeEngine {
            do {
                savedURL = try await engine.stop()
            } catch {
                saveError = error
            }
            self.activeEngine = nil
        }

        let config = activeConfig
        self.activeConfig = nil

        if !withError, let savedURL = savedURL {
            sendRecordingFinishedNotification(fileURL: savedURL)
            if UserDefaults.standard.bool(forKey: Preferences.kAutoClipboard) {
                copyToClipboard([savedURL as NSURL])
            }
        }

        state = withError ? .failed(error: NSError(domain: "Azayaka", code: -1, userInfo: [NSLocalizedDescriptionKey: "Recording failed".local])) : .idle
        if let saveError {
            alertRecordingFailure(saveError, whileSaving: true)
        }
    }

    private func cleanupFailedStart() async {
        if let stream = stream {
            try? await stream.stopCapture()
            self.stream = nil
        }
        _ = try? await activeEngine?.stop()
        self.activeEngine = nil
        self.activeConfig = nil
        self.state = .idle
    }

    // MARK: - SCStreamOutput

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of outputType: SCStreamOutputType) {
        guard sampleBuffer.isValid else { return }
        activeEngine?.handleSampleBuffer(sampleBuffer, of: outputType)
    }

    // MARK: - SCStreamDelegate

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        print("Closing stream with error:\n".local, error)
        Task { @MainActor in
            await self.stopRecording(withError: true)
        }
    }

    // MARK: - Helpers

    func getRecordingLength() -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.minute, .second]
        formatter.zeroFormattingBehavior = .pad
        formatter.unitsStyle = .positional

        if #available(macOS 15, *), let sysEngine = activeEngine as? SystemEngine {
            if sysEngine.recordedDuration.seconds.isNaN { return "00:00" }
            return formatter.string(from: sysEngine.recordedDuration.seconds) ?? "Unknown".local
        }

        if case .recording(let startedAt, _) = state {
            return formatter.string(from: Date.now.timeIntervalSince(startedAt)) ?? "Unknown".local
        }

        return "--:--"
    }

    func getRecordingSize() -> String {
        let byteFormat = ByteCountFormatter()
        byteFormat.allowedUnits = [.useMB]
        byteFormat.countStyle = .file

        if #available(macOS 15, *), let sysEngine = activeEngine as? SystemEngine {
            return byteFormat.string(fromByteCount: sysEngine.recordedFileSize)
        }

        if case .recording(_, let fileURL) = state {
            do {
                let fileAttr = try FileManager.default.attributesOfItem(atPath: fileURL.path)
                if let size = fileAttr[.size] as? Int64 {
                    return byteFormat.string(fromByteCount: size)
                }
            } catch {
                print("Failed to fetch file size: ".local, error.localizedDescription)
            }
        }

        return "Unknown".local
    }

    private func getFilePath(for streamType: StreamType) -> URL? {
        let ud = UserDefaults.standard
        var fileEnding = ""
        if streamType == .systemaudio {
            var ending = ud.string(forKey: Preferences.kAudioFormat) ?? "aac"
            switch ending {
            case AudioFormat.aac.rawValue, AudioFormat.alac.rawValue: ending = "m4a"
            case AudioFormat.flac.rawValue: ending = "flac"
            case AudioFormat.opus.rawValue: ending = "ogg"
            default: break
            }
            fileEnding = ending
        } else {
            fileEnding = ud.string(forKey: Preferences.kVideoFormat) ?? "mp4"
        }

        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "y-MM-dd HH.mm.ss"
        var fileName = ud.string(forKey: Preferences.kFileName)
        if fileName == nil || fileName?.isEmpty == true {
            fileName = "Recording at %t".local
        }
        let fileNameWithDates = (fileName ?? "Recording at %t".local).replacingOccurrences(of: "%t", with: dateFormatter.string(from: Date())).prefix(Int(NAME_MAX) - 5)

        guard let saveDirectory = ud.string(forKey: Preferences.kSaveDirectory), !saveDirectory.isEmpty else {
            return nil
        }
        do {
            try FileManager.default.createDirectory(atPath: saveDirectory, withIntermediateDirectories: true, attributes: nil)
        } catch {
            print("Failed to create destination folder: ".local + error.localizedDescription)
        }

        let path = "\(saveDirectory)/\(fileNameWithDates).\(fileEnding)"
        return URL(fileURLWithPath: path)
    }

    private func getAudioSettings() -> [String: Any] {
        let ud = UserDefaults.standard
        var audioSettings: [String: Any] = [AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2]
        switch ud.string(forKey: Preferences.kAudioFormat) {
        case AudioFormat.aac.rawValue:
            audioSettings[AVFormatIDKey] = kAudioFormatMPEG4AAC
            audioSettings[AVEncoderBitRateKey] = ud.integer(forKey: Preferences.kAudioQuality) * 1000
        case AudioFormat.alac.rawValue:
            audioSettings[AVFormatIDKey] = kAudioFormatAppleLossless
            audioSettings[AVEncoderBitDepthHintKey] = 16
        case AudioFormat.flac.rawValue:
            audioSettings[AVFormatIDKey] = kAudioFormatFLAC
        case AudioFormat.opus.rawValue:
            audioSettings[AVFormatIDKey] = ud.string(forKey: Preferences.kAudioFormat) != VideoFormat.mp4.rawValue ? kAudioFormatOpus : kAudioFormatMPEG4AAC
            audioSettings[AVEncoderBitRateKey] = ud.integer(forKey: Preferences.kAudioQuality) * 1000
        default:
            break
        }
        return audioSettings
    }

    private func createContentFilter(streamType: StreamType, targetDisplay: SCDisplay?, targetWindow: SCWindow?, availableContent: SCShareableContent?) -> SCContentFilter? {
        let ud = UserDefaults.standard
        if streamType == .window {
            guard let window = targetWindow else { return nil }
            return SCContentFilter(desktopIndependentWindow: window)
        } else {
            let excluded = availableContent?.applications.filter { app in
                Bundle.main.bundleIdentifier == app.bundleIdentifier && ud.bool(forKey: Preferences.kHideSelf)
            } ?? []
            guard let targetDisplay = targetDisplay ?? availableContent?.displays.first else { return nil }
            return SCContentFilter(display: targetDisplay, excludingApplications: excluded, exceptingWindows: [])
        }
    }

    private func createStreamConfig(streamType: StreamType, filter: SCContentFilter, targetDisplay: SCDisplay?, targetWindow: SCWindow?, availableContent: SCShareableContent?) -> (SCStreamConfiguration, width: Int, height: Int) {
        let ud = UserDefaults.standard
        let audioOnly = (streamType == .systemaudio)
        var conf = SCStreamConfiguration()
        if #available(macOS 15.0, *), !audioOnly {
            if ud.bool(forKey: Preferences.kEnableHDR) {
                conf = SCStreamConfiguration(preset: .captureHDRStreamCanonicalDisplay)
            }
            conf.captureMicrophone = ud.bool(forKey: Preferences.kRecordMic) && !audioOnly
        }

        var width = 2
        var height = 2

        if !audioOnly {
            if #available(macOS 14, *) {
                let scale = ud.bool(forKey: Preferences.kHighResolution) ? Int(filter.pointPixelScale) : 1
                width = Int(filter.contentRect.width) * scale
                height = Int(filter.contentRect.height) * scale
            } else {
                let scale = Int(
                    (targetDisplay != nil
                        ? NSScreen.screens.first(where: { $0.displayID == targetDisplay?.displayID })?.backingScaleFactor
                        : NSScreen.main?.backingScaleFactor)
                    ?? 1)
                width = streamType == .screen
                    ? (targetDisplay?.width ?? availableContent?.displays.first?.width ?? 1920) * scale
                    : Int((targetWindow?.frame.width ?? 1920) * CGFloat(scale))
                height = streamType == .screen
                    ? (targetDisplay?.height ?? availableContent?.displays.first?.height ?? 1080) * scale
                    : Int((targetWindow?.frame.height ?? 1080) * CGFloat(scale))
            }
        }

        conf.width = width
        conf.height = height
        conf.queueDepth = 5
        conf.minimumFrameInterval = CMTime(value: 1, timescale: audioOnly ? CMTimeScale.max : CMTimeScale(ud.integer(forKey: Preferences.kFrameRate)))
        conf.showsCursor = ud.bool(forKey: Preferences.kShowMouse)
        conf.capturesAudio = true
        let audioSettings = getAudioSettings()
        conf.sampleRate = (audioSettings[AVSampleRateKey] as? Int) ?? 48000
        conf.channelCount = (audioSettings[AVNumberOfChannelsKey] as? Int) ?? 2
        return (conf, width, height)
    }

    private func validateOutputDirectory() -> Bool {
        let ud = UserDefaults.standard
        let saveDirectory = ud.string(forKey: Preferences.kSaveDirectory)
        if getOutputDirectoryStatus(path: saveDirectory) == .valid {
            return true
        }

        let folderName: String
        if let saveDirectory = saveDirectory, !saveDirectory.isEmpty {
            folderName = URL(fileURLWithPath: saveDirectory).lastPathComponent
        } else {
            folderName = ""
        }
        let alert = NSAlert()
        alert.messageText = "Output directory issue!".local
        alert.informativeText = folderName.isEmpty
            ? "There is an issue with the output directory. Please select a valid output directory in Preferences.".local
            : String(format: "The output directory “%@” could not be accessed. It may have been moved, removed, or is invalid.\n\nPlease select a valid output directory in Preferences.".local, folderName)
        alert.addButton(withTitle: "Open Preferences".local)
        alert.addButton(withTitle: "Cancel".local)
        alert.alertStyle = .warning

        if alert.runModal() == .alertFirstButtonReturn {
            if let appDelegate = NSApp.delegate as? AppDelegate {
                appDelegate.openPreferencesTab(.destination)
            }
        }
        return false
    }

    private func alertRecordingFailure(_ error: Error, whileSaving: Bool = false) {
        let alert = NSAlert()
        alert.messageText = "Capture failed!".local
        if whileSaving {
            let reason = (error as NSError).localizedFailureReason ?? error.localizedDescription
            alert.informativeText = String(format: "Couldn't save the full recording:\n“%@”".local, reason)
        } else {
            alert.informativeText = String(format: "Couldn't start the recording:\n“%@”\n\nIt is possible that the recording settings, such as HDR or the encoder, are not compatible with your device.\n\nPlease check Azayaka's preferences.".local, error.localizedDescription)
        }
        alert.addButton(withTitle: "Okay".local)
        alert.alertStyle = .critical
        alert.runModal()
    }

    private func sendRecordingFinishedNotification(fileURL: URL) {
        let un = UNUserNotificationCenter.current()
        un.requestAuthorization(options: [.alert]) { (authorised, error) in
            if authorised {
                let autoCopy = UserDefaults.standard.bool(forKey: Preferences.kAutoClipboard)
                let content = UNMutableNotificationContent()
                content.title = autoCopy ? "Recording Completed and Copied".local : "Recording Completed".local
                let filePath = fileURL.path
                content.body = String(format: "File saved to: %@".local, filePath)
                content.userInfo = ["recordingFilePath": filePath]

                let trashButton = UNNotificationAction(identifier: "moveRecordingToTrash", title: "Move to Trash".local, options: .destructive)
                let copyButton = UNNotificationAction(identifier: "copyRecordingToClipboard", title: "Copy to Clipboard".local, options: .destructive)
                let notificationCategory = UNNotificationCategory(
                    identifier: "recordingFinished",
                    actions: autoCopy ? [trashButton] : [trashButton, copyButton],
                    intentIdentifiers: [])
                un.setNotificationCategories([notificationCategory])
                content.sound = UNNotificationSound.default
                content.categoryIdentifier = "recordingFinished"
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 0.5, repeats: false)
                let request = UNNotificationRequest(identifier: "azayaka.completed.\(Date.now)", content: content, trigger: trigger)
                un.add(request) { error in
                    if let error = error { print("Notification failed to send: \(error.localizedDescription)") }
                }
            }
        }
    }

    private func copyToClipboard(_ content: [any NSPasteboardWriting]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(content)
    }
}
