import AppKit
import ScreenCaptureKit

@MainActor
extension AppDelegate {
    @objc func prepRecord(_ sender: NSMenuItem) {
        guard let content = availableContent else { return }
        let target: RecordingTarget
        switch sender.identifier?.rawValue {
        case "display":
            guard let display = content.displays.first(where: { sender.title == $0.displayID.description }) else { return }
            target = .display(display)
        case "window":
            guard let window = content.windows.first(where: { sender.title == $0.windowID.description }) else { return }
            target = .window(window)
        case "audio":
            guard let display = content.displays.first else { return }
            target = .systemAudio(display)
        default:
            return
        }
        startRecording(target, content: content)
    }

    func startRecording(_ target: RecordingTarget, content: SCShareableContent) {
        guard !terminationPending else { return }
        RecordingService.shared.startRecording(RecordingRequest(target: target, content: content, defaults: ud))
    }

    @objc func skipCountdown() {
        CountdownManager.shared.finishCountdown(startRecording: true)
    }

    @objc func stopRecording() {
        Task { await RecordingService.shared.stopRecording() }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey(rawValue: "NSScreenNumber")] as? CGDirectDisplayID
    }
}
