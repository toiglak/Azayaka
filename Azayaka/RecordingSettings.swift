import AppKit
import AVFoundation
import ScreenCaptureKit

enum RecordingTarget {
    case display(SCDisplay)
    case window(SCWindow)
    case systemAudio(SCDisplay)

    var audioOnly: Bool {
        if case .systemAudio = self { return true }
        return false
    }

    @MainActor var name: String {
        switch self {
        case .display(let display):
            return NSScreen.screens.first { $0.displayID == display.displayID }?.localizedName
                ?? String(format: "Display %lld".local, Int64(display.displayID))
        case .window(let window):
            return window.owningApplication?.applicationName.uppercased() ?? "A window".local
        case .systemAudio:
            return "System Audio".local
        }
    }

    func makeFilter(excluding applications: [SCRunningApplication]) -> SCContentFilter {
        switch self {
        case .display(let display), .systemAudio(let display):
            return SCContentFilter(display: display, excludingApplications: applications, exceptingWindows: [])
        case .window(let window):
            return SCContentFilter(desktopIndependentWindow: window)
        }
    }

    @MainActor func dimensions(filter: SCContentFilter, highResolution: Bool) -> (Int, Int) {
        switch self {
        case .systemAudio:
            return (2, 2)
        default:
            if #available(macOS 14, *) {
                let scale = highResolution ? CGFloat(filter.pointPixelScale) : 1
                return (Int(filter.contentRect.width * scale), Int(filter.contentRect.height * scale))
            }
        }

        switch self {
        case .display(let display):
            let scale = highResolution ? NSScreen.screens.first { $0.displayID == display.displayID }?.backingScaleFactor ?? 1 : 1
            return (Int(CGFloat(display.width) * scale), Int(CGFloat(display.height) * scale))
        case .window(let window):
            let scale = highResolution ? NSScreen.main?.backingScaleFactor ?? 1 : 1
            return (Int(window.frame.width * scale), Int(window.frame.height * scale))
        case .systemAudio:
            return (2, 2)
        }
    }
}

struct RecordingSettings {
    static let sampleRate = 48_000
    static let channelCount = 2

    let frameRate: Int32
    let videoQuality: Double
    let videoFormat: VideoFormat
    let encoder: Encoder
    let audioFormat: AudioFormat
    let audioQuality: AudioQuality
    let recordMic: Bool
    let highResolution: Bool
    let hdr: Bool
    let hideSelf: Bool
    let showCursor: Bool
    let useSystemRecorder: Bool
    let countdown: Int
    let directory: String?
    let filename: String
    let copyToClipboard: Bool

    init(defaults: UserDefaults) {
        let rate = defaults.integer(forKey: Preferences.kFrameRate)
        frameRate = [15, 24, 25, 30, 60, 120].contains(rate) ? Int32(rate) : 60
        let quality = defaults.double(forKey: Preferences.kVideoQuality)
        videoQuality = (0.3...1).contains(quality) ? quality : 1
        videoFormat = VideoFormat(rawValue: defaults.string(forKey: Preferences.kVideoFormat) ?? "") ?? .mp4
        encoder = Encoder(rawValue: defaults.string(forKey: Preferences.kEncoder) ?? "") ?? .h264
        audioFormat = AudioFormat(rawValue: defaults.string(forKey: Preferences.kAudioFormat) ?? "") ?? .aac
        audioQuality = AudioQuality(rawValue: defaults.integer(forKey: Preferences.kAudioQuality)) ?? .high
        recordMic = defaults.bool(forKey: Preferences.kRecordMic)
        highResolution = defaults.bool(forKey: Preferences.kHighResolution)
        hdr = defaults.bool(forKey: Preferences.kEnableHDR)
        hideSelf = defaults.bool(forKey: Preferences.kHideSelf)
        showCursor = defaults.bool(forKey: Preferences.kShowMouse)
        useSystemRecorder = defaults.bool(forKey: Preferences.kSystemRecorder)
        countdown = max(0, defaults.integer(forKey: Preferences.kCountdownSecs))
        directory = defaults.string(forKey: Preferences.kSaveDirectory)
        filename = defaults.string(forKey: Preferences.kFileName) ?? ""
        copyToClipboard = defaults.bool(forKey: Preferences.kAutoClipboard)
    }

    var videoFileType: AVFileType { videoFormat == .mov ? .mov : .mp4 }
    var videoCodec: AVVideoCodecType { encoder == .h265 ? .hevc : .h264 }

    var audioFileExtension: String {
        switch audioFormat {
        case .aac, .alac: return "m4a"
        case .flac: return "flac"
        case .opus: return "caf"
        }
    }

    func audioOutputSettings(audioOnly: Bool) -> [String: Any] {
        let format = !audioOnly && videoFormat == .mp4 && audioFormat == .opus ? .aac : audioFormat
        var settings: [String: Any] = [AVSampleRateKey: Self.sampleRate, AVNumberOfChannelsKey: Self.channelCount]
        switch format {
        case .aac, .opus:
            settings[AVFormatIDKey] = format == .aac ? kAudioFormatMPEG4AAC : kAudioFormatOpus
            settings[AVEncoderBitRateKey] = audioQuality.rawValue * 1000
        case .alac:
            settings[AVFormatIDKey] = kAudioFormatAppleLossless
            settings[AVEncoderBitDepthHintKey] = 16
        case .flac:
            settings[AVFormatIDKey] = kAudioFormatFLAC
        }
        return settings
    }

    func recordingName(at date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "y-MM-dd HH.mm.ss"
        let template = filename.isEmpty ? "Recording at %t".local : filename
        return template.replacingOccurrences(of: "%t", with: formatter.string(from: date))
    }
}

struct RecordingRequest {
    let target: RecordingTarget
    let settings: RecordingSettings
    let excludedApplications: [SCRunningApplication]

    init(target: RecordingTarget, content: SCShareableContent, defaults: UserDefaults) {
        self.target = target
        settings = RecordingSettings(defaults: defaults)
        excludedApplications = settings.hideSelf ? content.applications.filter {
            $0.bundleIdentifier == Bundle.main.bundleIdentifier
        } : []
    }
}
