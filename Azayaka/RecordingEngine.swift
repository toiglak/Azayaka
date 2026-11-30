import ScreenCaptureKit

enum CaptureEnd {
    case notStarted
    case stopped(CMTime)
    case stopFailed(CMTime, Error)

    var time: CMTime? {
        switch self {
        case .notStarted: return nil
        case .stopped(let time), .stopFailed(let time, _): return time
        }
    }
}

protocol RecordingEngine: AnyObject {
    @MainActor func prepare(stream: SCStream) async throws
    @MainActor func finish(_ end: CaptureEnd, stream: SCStream) async throws
}

typealias RecordingFailureHandler = @MainActor @Sendable (Error) -> Void
